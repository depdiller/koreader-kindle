local scenarioDir = assert(os.getenv("KINDLE_UI_DIR")) .. "/menu-design/"
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")
local time = require("ui/time")

local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
local mode = assert(os.getenv("KINDLE_MENU_DESIGN"))
local baseline = os.getenv("KINDLE_DESIGN_BASELINE") == "1"
local rare_baseline = baseline or os.getenv("KINDLE_RARE_MENU_BASELINE") == "1"
local screen = Device.screen

local function shot(name)
    UIManager:forceRePaint()
    screen:shot(output .. "/" .. name .. ".png")
end

local function tap(button)
    local box = button.dimen
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap", time = time.now(),
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + 2 },
    }))
end

local function label(item)
    return item.text_func and item.text_func() or item.text or ""
end

local function choose(menu, name)
    for _, item in ipairs(menu.item_table) do
        if label(item):find(name, 1, true) then
            menu:onMenuSelect(item)
            return
        end
    end
    error("Could not find " .. name)
end

local function captureDialog(file, open, layout)
    open()
    local dialog = assert(UIManager:getTopmostVisibleWidget())
    local rows = assert(dialog.buttons, "Expected ButtonDialog")
    local visual_only = 0
    for _, row in ipairs(rows) do
        for _, button in ipairs(row) do
            if button.enabled == false and button.text
                    and (button.text:find("────", 1, true) or button.text:find("━━━━", 1, true)) then
                visual_only = visual_only + 1
            end
        end
    end
    shot(file)
    if not baseline then assert(visual_only == 0, "Fake separator in " .. file) end
    layout:write(string.format("%s\t%d\t%d\n", file, #rows, visual_only))
    dialog:onClose()
end

local function pickButton(dialog, text)
    for _, row in ipairs(dialog.buttontable.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == text then
                tap(button)
                return
            end
        end
    end
    error("Could not find button " .. text)
end

local capturePanelManagers, captureLongChatOptions = assert(loadfile(scenarioDir .. "panels.lua")){
    baseline = baseline, pickButton = pickButton, rare_baseline = rare_baseline,
    screen = screen, shot = shot, tap = tap,
}
local captureSearchTerms = assert(loadfile(scenarioDir .. "search.lua")){
    pickButton = pickButton, rare_baseline = rare_baseline, shot = shot, tap = tap,
}
local function project(reader)
    assert(loadfile(scenarioDir .. "settings.lua")){
        baseline = baseline, choose = choose, label = label, output = output, shot = shot,
        tap = tap,
    }(reader)
    local plugin = assert(reader.koassistant)
    captureLongChatOptions(reader)
    captureSearchTerms(reader)
    local features = plugin.settings:readSetting("features")
    features.custom_providers = {{ id = "fixture", name = "Fixture Provider" }}
    local backup_manager = require("koassistant_backup_manager")
    local manifest = { contents = { settings = true, config_files = true } }
    local backup = { name = "Fixture Backup", size = 1234 }
    local original_list = backup_manager.listBackups
    backup_manager.listBackups = function() return { backup } end
    local dialogs = assert(io.open(output .. "/dialogs.tsv", "w"))
    dialogs:write("dialog\trows\tpseudo_separators\n")
    captureDialog("custom-providers", function() plugin:showManageCustomProvidersMenu() end, dialogs)
    captureDialog("custom-reset", function() plugin:showCustomResetDialog() end, dialogs)
    captureDialog("create-backup", function() plugin:showCreateBackupDialog() end, dialogs)
    captureDialog("restore-options", function()
        plugin:_showRestoreOptionsDialog(backup_manager, backup, manifest)
    end, dialogs)
    captureDialog("restore-list", function() plugin:showRestoreBackupDialog() end, dialogs)
    captureDialog("backup-list", function() plugin:showBackupListDialog() end, dialogs)
    dialogs:close()
    backup_manager.listBackups = original_list

    local service = plugin.action_service
    local get_actions, get_action = service.getQuickActions, service.getAction
    local names = {
        "Compare the Northern Harbour Observatory records with the Western Atlas",
        "Compare the Northern Harbour Observatory records with the Eastern Atlas",
    }
    service.getQuickActions = function() return { "audit-west", "audit-east" } end
    service.getAction = function(_, context, id)
        assert(context == "book")
        return { id = id, text = id == "audit-west" and names[1] or names[2] }
    end
    plugin:onKOAssistantQuickActions()
    local quick = assert(UIManager:getTopmostVisibleWidget())
    assert(quick.title == "Quick Actions")
    local measurements = assert(io.open(output .. "/quick-actions.tsv", "w"))
    measurements:write("label\twidth\theight\tshrank\twrapped\tfont\n")
    for i, name in ipairs(names) do
        local row = quick.buttontable.buttons_layout[i]
        local button = row[1]
        assert(#row == 1 and button.text == name)
        measurements:write(string.format("%s\t%d\t%d\t%s\t%s\t%d\n", name, button.dimen.w, button.dimen.h,
            tostring(button.did_truncation_tweaks == true), tostring(button.label_widget.vertical_string_list ~= nil),
            button.label_widget.face.orig_size))
        if not baseline then
            assert(not button.did_truncation_tweaks and not button.label_widget.line_with_ellipsis)
            assert(button.label_widget.face.orig_size == 16, "Wrapped Quick Actions must use the panel's label size")
        end
    end
    if not baseline then
        for _, row in ipairs(quick.buttontable.buttons_layout) do
            for _, button in ipairs(row) do
                assert(button.label_widget.face.orig_size == 16 and not button.did_truncation_tweaks,
                    "Quick Actions use different label sizes")
            end
        end
    end
    measurements:close()
    shot("quick-actions-long")
    quick:onClose()
    service.getQuickActions, service.getAction = get_actions, get_action
    capturePanelManagers(plugin)

    return assert(loadfile(scenarioDir .. "artifacts.lua")){
        baseline = baseline, output = output, pickButton = pickButton,
        rare_baseline = rare_baseline, screen = screen, shot = shot, tap = tap,
    }(reader, plugin)
end

local wordPosition, stock = assert(loadfile(scenarioDir .. "stock.lua")){
    output = output, screen = screen, shot = shot,
}
local function run(remaining)
    local reader = require("apps/reader/readerui").instance
    if remaining > 0 and (not reader or UIManager:getTopmostVisibleWidget() ~= reader) then
        UIManager:scheduleIn(0.1, function() run(remaining - 1) end)
        return
    end
    local function continue(err)
        if err then
            print(err)
            UIManager:quit(1)
            return
        end
        local ok, result = xpcall(function()
            assert(reader and UIManager:getTopmostVisibleWidget() == reader, "Fixture book did not open")
            if mode == "stock" then stock(reader) else return project(reader) end
        end, debug.traceback)
        if not ok then
            print(result)
            UIManager:quit(1)
            return
        end
        UIManager:tickAfterNext(function()
            if result then
                -- A scheduled callback can run before the queued refreshes release closed widgets.
                UIManager:forceRePaint()
                -- Compiled LuaJIT traces can keep otherwise unreachable fixtures alive.
                jit.flush()
            end
            collectgarbage("collect")
            collectgarbage("collect")
            local retained = result and next(result)
            if retained then
                print("A closed artifact picker retained its " .. retained)
                UIManager:quit(1)
            else
                print("KINDLE_UI_TEST_OK")
                UIManager:quit(0)
            end
        end)
    end
    if baseline then
        continue()
        return
    end
    local ok, err = xpcall(function()
        assert(reader and UIManager:getTopmostVisibleWidget() == reader, "Fixture book did not open")
        local directory = assert(os.getenv("KINDLE_MENU_DESIGN_SCENARIO"):match("^(.+)/[^/]+$"))
        local control = dofile(directory .. "/stock-controls.lua")
        control.native(output)
        control.captions(output)
        control.dividers(output)
        if mode == "stock" then
            control.native(output, true)
            control.standalone(output, assert(os.getenv("KINDLE_STANDALONE_ASSISTANT_MODULES")))
        end
        control.wikipedia(reader, output, mode, continue)
    end, debug.traceback)
    if not ok then continue(err) end
end

UIManager:nextTick(function() run(100) end)
