-- The same workflow on stock KOReader with the plugin and in the integrated build.
local UI = require("ui/uimanager")
local Device = require("device")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local time = require("ui/time")
local lfs = require("libs/libkoreader-lfs")

local function tap(dialog, text)
    for _, row in ipairs(dialog.buttontable.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == text then
                local b = button.dimen
                assert(button.enabled ~= false and b.w > 0 and b.h > 0)
                UI:sendEvent(Event:new("Gesture", { ges = "tap", time = time.now(),
                    pos = Geom:new{x = b.x + math.floor(b.w/2), y = b.y + math.floor(b.h/2)} }))
                UI:forceRePaint()
                return
            end
        end
    end
    error("Export missing " .. text)
end

return function(reader, _, probe, finish)
    local History = require("koassistant_chat_history_manager")
    local Browser = require("koassistant_chat_history_dialog")
    local history = History:new()
    local state = "assistant.export/clipboard-file-and-folder-selector"
    local prefix = os.getenv("KINDLE_ACCEPT_GROUP") == "history" and "integrated-" or "standalone-"
    local function shot(name, dialog)
        UI:forceRePaint()
        assert(UI:isWidgetShown(dialog))
        local b = (dialog.movable or dialog).dimen
        assert(b.w > 0 and b.h > 0)
        probe(state, prefix .. name, table.concat({b.x,b.y,b.w,b.h}, ","))
    end
    local output = assert(os.getenv("KINDLE_TEST_OUTPUT"))
    local book = output .. "/Harbour.txt"
    local file = assert(io.open(book, "w"))
    file:write("The lighthouse")
    file:close()
    local dir = assert(os.getenv("KINDLE_ACCEPT_SCRATCH")) .. "/Harbour-" .. prefix
    assert(lfs.mkdir(dir))
    assert(lfs.mkdir(dir .. "/Reports"))
    local old_home = G_reader_settings:readSetting("home_dir")
    G_reader_settings:saveSetting("home_dir", dir)
    G_reader_settings:saveSetting("chat_storage_version", 2)
    assert(history:saveChatToDocSettings(nil, {
        document_path = book, id = "harbour", title = "Harbour", book_title = "Chart",
        timestamp = 1700000010, model = "local",
        messages = { {role = "user", content = "Where?"}, {role = "assistant", content = "By the lighthouse."} },
    }))
    local config = {features = {history_copy_content = "ask", export_save_directory = "ask"}}
    Browser:showChatHistoryBrowser(reader or {}, book, history, config)
    UI:forceRePaint()
    local menu = assert(Browser.current_menu)
    local function choose(label)
        menu:onMenuSelect(assert(menu.item_table[1]))
        UI:forceRePaint()
        tap(Browser.current_options_dialog, "Export")
        assert(Browser.current_options_dialog.title == "Export Content")
        tap(Browser.current_options_dialog, label)
        assert(Browser.current_options_dialog.title == "Export Chat")
    end
    for i, label in ipairs({"Full (metadata + chat)", "Question + Response", "Response only", "Everything (debug)"}) do
        choose(label)
        shot("export-action-" .. i, Browser.current_options_dialog)
        tap(Browser.current_options_dialog, "Copy to Clipboard")
        local copied = Device.input.getClipboardText()
        assert(copied:find("By the lighthouse.", 1, true))
        assert((copied:find("Where?", 1, true) ~= nil) == (i ~= 3))
        if UI:getTopmostVisibleWidget() ~= menu then UI:close(UI:getTopmostVisibleWidget()) end
        assert(UI:isWidgetShown(menu))
    end
    menu:onMenuSelect(menu.item_table[1])
    UI:forceRePaint()
    tap(Browser.current_options_dialog, "Export")
    shot("export-content", Browser.current_options_dialog)
    tap(Browser.current_options_dialog, "Response only")
    tap(Browser.current_options_dialog, "Save to File")
    local picker = UI:getTopmostVisibleWidget()
    assert(getmetatable(picker) == require("ui/widget/pathchooser") and picker.path == dir)
    shot("export-folder", picker)
    picker:onMenuHold({path = dir .. "/Reports"})
    shot("export-confirm", assert(picker.button_dialog))
    UI:close(picker.button_dialog)
    UI:close(picker)
    Browser:closeAllDialogs()
    G_reader_settings:saveSetting("home_dir", old_home)
    assert(lfs.rmdir(dir .. "/Reports"))
    assert(lfs.rmdir(dir))
    finish(true)
end
