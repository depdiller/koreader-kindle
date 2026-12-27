local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local observe = controls.observe
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery

local function invokeText(dialog, label)
    for _, row in ipairs(dialog.buttons) do
        for _, button in ipairs(row) do
            if button.text == label then return button.callback() end
        end
    end
    error("Missing button: " .. label)
end

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local Browser = require("koassistant_chat_history_dialog")
    local history = History:new()
    local key = "__MULTI_BOOK_CHATS__"
    local function captureExport(dialog, name, selected)
        UIManager:forceRePaint()
        Device.screen:shot(output .. "/" .. name .. ".png")
        local target = require("kindle_action_layout").target()
        local control
        for _, row in ipairs(dialog.buttontable.buttons_layout) do
            local button = row[1]
            assert(button.dimen.h >= target and not button.did_truncation_tweaks,
                "Invalid History Export target: " .. button.text)
            if button.text == selected then control = button end
        end
        return control
    end
    local answer = "Both books describe the same harbour from different perspectives."
    local books = {
        { title = "The First Harbour", authors = "First Author" },
        { title = "The Second Harbour", authors = "Second Author" },
    }
    local question = "How do the two descriptions differ?"
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local restore_query
    local function done(ok, err)
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
        Browser:closeAllDialogs()
        finish(ok, err)
    end
    local function stage(callback)
        local ok, err = xpcall(callback, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            done(false, err)
        end
    end

    stage(function()
        G_reader_settings:saveSetting("chat_storage_version", 2)
        local general_count = #history:getGeneralChats()
        restore_query = replaceQuery(function(_, _, done) done(true, answer) end)
        local composer = Dialogs.showChatGPTDialog(nil, "Two books selected for comparison.", { features = {
            _focused_composer = true, is_multi_book_context = true, books_info = books, auto_save_all_chats = true,
        } }, nil, reader.koassistant)
        composer:setInputText(question, true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.8, function()
            stage(function()
                restore_query()
                restore_query = nil
                local viewer = assert(_G.ActiveChatViewer)
                local id = assert(viewer.original_history.chat_id, "Compare books never reached auto-save")
                local auto_saved = assert(history:getChatById(key, id), "Compare books saved to the wrong origin")
                assert(#auto_saved.metadata.books_info == 2, "Auto-save did not record both books")
                UIManager:forceRePaint()
                local history_action = assert(viewer.button_table:getButtonById("save_destinations"))
                assert(history_action.text == "Chat History")
                history_action.callback()
                assert(not viewer._actions_menu, "Chat History opened a one-item Save menu")
                local general_same = #history:getGeneralChats() == general_count
                -- Keep the visible creation date identical across isolated runs.
                assert(history:updateMultiBookChat(id, { timestamp = 1704103200 }))
                local saved = assert(history:getChatById(key, id))
                assert(#saved.metadata.books_info == 2, "Manual Save removed the book list")
                local title = ("界"):rep(15)
                assert(history:renameChat(key, id, title))
                UIManager:close(viewer)
                local notice = UIManager:getTopmostVisibleWidget()
                if notice.timeout then UIManager:close(notice) end
                local config = { features = {
                    history_copy_content = "full", export_style = "markdown", export_save_directory = "ask",
                } }
                Browser:showChatHistoryBrowser(reader, key, history, config)
                local menu = assert(Browser.current_menu)
                local entry
                for _, item in ipairs(menu.item_table) do
                    if item.text:find(title, 1, true) then entry = item break end
                end
                menu:onMenuSelect(assert(entry, "Compare books missing from History"))
                invokeText(assert(Browser.current_options_dialog), "Export")
                tapButton(assert(captureExport(Browser.current_options_dialog,
                    "chat-multi-book-history-export", "Copy to Clipboard")))
                local contents = Device.input.getClipboardText()
                assert(contents:find("**Books:**", 1, true) and contents:find('1. "The First Harbour" by First Author', 1, true)
                    and contents:find('2. "The Second Harbour" by Second Author', 1, true)
                    and contents:find(answer, 1, true), "Full History export removed the comparison metadata or answer")
                assert(general_same, "Manual Save changed the General chat history")
                observe(output, "saved-history", {
                    entry = entry.text, book_count = #saved.metadata.books_info, general_same = general_same,
                })
                if os.getenv("KINDLE_ASSISTANT_FLOW_EVIDENCE") == "1" then
                    local evidence = assert(io.open(output .. "/assistant-chat-history.md", "wb"))
                    assert(evidence:write(contents))
                    evidence:close()
                end

                local PathChooser = require("ui/widget/pathchooser")
                local lfs = require("libs/libkoreader-lfs")
                local destination = output .. "/history-export"
                assert(lfs.mkdir(destination))
                local filename_stem = ("界"):rep(8) .. "_" .. os.date("%Y%m%d_%H%M%S", saved.timestamp)
                local previous_path = destination .. "/" .. filename_stem .. ".md"
                local previous = assert(io.open(previous_path, "wb"))
                assert(previous:write("An existing export"))
                assert(previous:close())
                UIManager:close(UIManager:getTopmostVisibleWidget())
                menu:onMenuSelect(entry)
                invokeText(assert(Browser.current_options_dialog), "Export")
                invokeText(assert(Browser.current_options_dialog), "Save to File")
                local chooser = UIManager:getTopmostVisibleWidget()
                assert(getmetatable(chooser) == PathChooser)
                chooser:changeToPath(destination)
                for _, item in ipairs(chooser.item_table) do
                    assert(item.path ~= previous_path, "A folder-only picker listed an unavailable file")
                end
                chooser:onMenuHold({ path = destination })
                local confirmation = assert(chooser.button_dialog)
                local rotation = Device.screen:getRotationMode()
                UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
                UIManager:scheduleIn(0.35, function()
                    stage(function()
                        UIManager:forceRePaint()
                        local reopened
                        for widget in UIManager:topdown_widgets_iter() do
                            if getmetatable(widget) == PathChooser then reopened = widget break end
                        end
                        assert(reopened and reopened ~= chooser and reopened.path == destination,
                            "History Export did not reflow the folder picker with its current directory")
                        assert(not UIManager:isWidgetShown(confirmation) and reopened.button_dialog
                            and UIManager:isWidgetShown(reopened.button_dialog),
                            "History Export lost the current folder confirmation after rotation")
                        Device.screen:shot(output .. "/chat-history-export-rotated.png")
                        invokeText(reopened.button_dialog, "Choose")
                        assert(not UIManager:isWidgetShown(reopened) and UIManager:isWidgetShown(menu))
                        local function readFile(path)
                            local file = assert(io.open(path, "rb"))
                            local text = assert(file:read("*a"))
                            file:close()
                            return text
                        end
                        assert(readFile(previous_path) == "An existing export", "Export overwrote the earlier file")
                        local new_path = destination .. "/" .. filename_stem .. "_2.md"
                        assert(readFile(new_path) == contents, "History file and clipboard exports differ")
                        local notice = UIManager:getTopmostVisibleWidget()
                        if notice.timeout then UIManager:close(notice) end
                        config.features.history_copy_content = "ask"
                        menu:onMenuSelect(entry)
                        invokeText(assert(Browser.current_options_dialog), "Export")
                        local content = assert(Browser.current_options_dialog)
                        captureExport(content, "chat-history-export-content")
                        UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                        UIManager:scheduleIn(0.35, function()
                            stage(function()
                                UIManager:forceRePaint()
                                assert(not UIManager:isWidgetShown(content))
                                invokeText(assert(Browser.current_options_dialog), "Full (metadata + chat)")
                                local action = assert(Browser.current_options_dialog)
                                UIManager:broadcastEvent(Event:new("SetRotationMode", (rotation + 1) % 4))
                                UIManager:scheduleIn(0.35, function()
                                    stage(function()
                                        UIManager:forceRePaint()
                                        assert(not UIManager:isWidgetShown(action))
                                        invokeText(assert(Browser.current_options_dialog), "Save to File")
                                        local orphan = UIManager:getTopmostVisibleWidget()
                                        assert(getmetatable(orphan) == PathChooser)
                                        Browser:closeAllDialogs()
                                        assert(not UIManager:isWidgetShown(orphan),
                                            "Closing History left its Export picker visible")
                                        UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
                                        done(true)
                                    end)
                                end)
                            end)
                        end)
                    end)
                end)
            end)
        end)
    end)
end
