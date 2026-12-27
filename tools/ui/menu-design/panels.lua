local UIManager = require("ui/uimanager")

local fixture = ...
local baseline = fixture.baseline
local pickButton = fixture.pickButton
local rare_baseline = fixture.rare_baseline
local screen = fixture.screen
local shot = fixture.shot
local tap = fixture.tap

local function capturePanelManagers(plugin)
    plugin:onKOAssistantQuickActions()
    local function openManager(text)
        local panel = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        tap(panel.title_bar.left_button)
        local chooser = UIManager:getTopmostVisibleWidget()
        UIManager:forceRePaint()
        pickButton(chooser, text)
        local manager = UIManager:getTopmostVisibleWidget()
        assert(manager.item_table and manager ~= chooser)
        return manager
    end
    local actions = openManager("Panel Actions")
    shot("panel-actions-manager")
    actions:onClose()
    local utilities = openManager("Panel Utilities")
    shot("panel-utilities-manager")
    local original_order = plugin.action_service:getQaUtilitiesOrder()[1]
    local first = assert(utilities.item_table[2])
    assert(first.util_id == original_order)
    utilities:onMenuHold(first)
    local move = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-move")
    local arrows = move.buttontable.buttons_layout[1]
    local target = require("kindle_action_layout").target()
    assert(not arrows[1].enabled and arrows[2].enabled)
    if not baseline then
        for _, button in ipairs(arrows) do
            assert(button.dimen.w >= target and button.dimen.h >= target, "Small reorder target")
        end
    end
    tap(arrows[2])
    local moved = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-moved")
    assert(plugin.action_service:getQaUtilitiesOrder()[2] == original_order, "Utility order did not change")
    moved:onClose()
    tap(utilities.title_bar.left_button)
    local settings = UIManager:getTopmostVisibleWidget()
    shot("panel-utilities-options")
    if not rare_baseline then
        local box = settings.movable[1].dimen
        local icon = utilities.title_bar.left_button.image.dimen
        assert(box.x == icon.x and box.y == icon.y + icon.h, "Utility options are detached from their icon")
        assert(box.y + box.h <= screen:getHeight(), "Utility options overflow the viewport")
    end
    pickButton(settings, "Reset to defaults")
    if not rare_baseline then
        assert(not utilities._assistant_submenu and not UIManager:isWidgetShown(settings),
            "Panel Utilities retained its dropdown")
    end
    local reset = UIManager:getTopmostVisibleWidget()
    assert(reset.text:find("Reset QA", 1, true))
    shot("panel-utilities-reset")
    reset:onClose()
    assert(plugin.action_service:getQaUtilitiesOrder()[2] == original_order, "Closing reset changed order")
    utilities:onClose()
    UIManager:getTopmostVisibleWidget():onClose()

    plugin:onKOAssistantAISettings()
    local sort = openManager("Sort Items")
    shot("panel-settings-manager")
    sort:onClose()
    UIManager:getTopmostVisibleWidget():onClose()
end

local function captureLongChatOptions(reader)
    local history = require("koassistant_chat_history_manager"):new()
    local browser = require("koassistant_chat_history_dialog")
    local path = reader.document.file
    local title = ("Northern Harbour navigation records and chart corrections "):rep(32) .. "Draft"
    local id = "long-title"
    assert(history:saveChatToDocSettings(reader, {
        id = id, document_path = path, title = title, timestamp = 1760000000,
        messages = { { role = "user", content = "Hello" } }, model = "Test model",
    }))
    browser:showChatsForDocument(reader, { path = path, title = "test-book" }, history, { features = {} })
    local menu = assert(browser.current_menu)
    if not rare_baseline then
        UIManager:forceRePaint()
        tap(menu.title_bar.left_button)
        local dropdown = assert(menu._assistant_submenu)
        UIManager:forceRePaint()
        shot("chat-history-title-menu")
        local icon = menu.title_bar.left_button.image.dimen
        assert(dropdown.dimen.x == icon.x and dropdown.dimen.y == icon.y + icon.h,
            "Chat History options are detached from their icon")
        UIManager:close(menu)
        assert(not UIManager:isWidgetShown(dropdown) and not browser.current_options_dialog,
            "Closing Chat History retained its dropdown")
        browser:showChatsForDocument(reader, { path = path, title = "test-book" }, history, { features = {} })
        menu = assert(browser.current_menu)
    end
    menu:onMenuSelect(assert(menu.item_table[1]))
    local options = assert(browser.current_options_dialog)
    shot("chat-options-long-title")
    if rare_baseline then
        browser:closeAllDialogs()
        return
    end
    assert(options.movable[1].dimen.h <= screen:getHeight(), "Chat options overflow the viewport")
    pickButton(options, "Rename")
    local editor = UIManager:getTopmostVisibleWidget()
    assert(editor:getInputText() == title, "Rename must preserve the complete chat title")
    UIManager:close(editor)
    menu:onMenuSelect(assert(menu.item_table[1]))
    options = assert(browser.current_options_dialog)
    if options.cropping_widget then options.cropping_widget:scrollToRatio(0, 1) end
    UIManager:forceRePaint()
    pickButton(options, "Close")
    assert(not UIManager:isWidgetShown(options), "The last action in Chat options is unreachable")
    browser:closeAllDialogs()
    assert(history:getChatByIdFromDocSettings(reader, id).title == title, "Opening the options changed the saved title")
end

return capturePanelManagers, captureLongChatOptions
