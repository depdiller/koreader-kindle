local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery
local dir = controls.dir

local checkEditors = dofile(dir .. "notebook-and-title.lua")

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local InputDialog = require("ui/widget/inputdialog")
    local Notebook = require("koassistant_notebook")
    local MultiConfirmBox = require("ui/widget/multiconfirmbox")
    local ReaderUI = require("apps/reader/readerui")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local document_path = reader.document.file
    local history = History:new()
    local initial_chats = #history:getChatsUnified(reader, document_path)
    local answer = "Local answer for the Save destinations fixture."
    local quote = "Original passage for the Save destinations fixture."
    local restore_query
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local function restoreStorage()
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
    end

    local function run(step)
        local ok, err = xpcall(step, debug.traceback)
        if not ok then
            if restore_query then restore_query() end
            restoreStorage()
            finish(false, err)
        end
    end

    local function openAnswer(auto_save, next_step)
        assert(not restore_query)
        restore_query = replaceQuery(function(_, _, callback) callback(true, answer) end)
        local composer = Dialogs.showChatGPTDialog(reader, quote, { features = {
            _focused_composer = true,
            auto_save_all_chats = auto_save,
            storage_key = auto_save and "__SKIP__" or nil,
        } }, nil, reader.koassistant)
        composer:setInputText("Where did this passage come from?", true)
        composer.button_table:getButtonById("send").callback()
        UIManager:scheduleIn(0.3, function()
            run(function()
                restore_query()
                restore_query = nil
                UIManager:forceRePaint()
                local viewer = assert(_G.ActiveChatViewer)
                assert(viewer.original_history and not viewer.original_history.chat_id,
                    "The answer was auto-saved before the Save fixture")
                next_step(viewer)
            end)
        end)
    end

    local function openSave(viewer)
        tapButton(assert(viewer.button_table:getButtonById("save_destinations")))
        local destinations = assert(viewer._actions_menu)
        return destinations
    end

    local function getTitleEditor()
        for widget in UIManager:topdown_widgets_iter() do
            if getmetatable(widget) == InputDialog and widget.title == "Save Chat" then return widget end
        end
        error("Chat History did not open the title editor for an unsaved answer")
    end

    local function openHistory(viewer)
        tapButton(assert(openSave(viewer):getButtonById("save_chat")))
        return getTitleEditor()
    end

    local function openNotebook(viewer, command)
        local button = assert(openSave(viewer):getButtonById("save_to_notebook"))
        tapButton(button)
        if command == "append_chat" and button.text == "Add to Notebook" then
            assert(not viewer._actions_menu, "Adding the first notebook entry opened a menu")
        else
            tapButton(assert(viewer._actions_menu:getButtonById(command)))
        end
        return UIManager:getTopmostVisibleWidget()
    end

    local function rotate(mode, next_step)
        UIManager:broadcastEvent(Event:new("SetRotationMode", mode))
        UIManager:scheduleIn(0.3, function()
            run(function()
                UIManager:forceRePaint()
                next_step(assert(_G.ActiveChatViewer))
            end)
        end)
    end

    local function saveTitle(dialog)
        for _, row in ipairs(dialog.button_table.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == "Save" then
                    tapButton(button)
                    return
                end
            end
        end
        error("Chat title editor has no Save button")
    end

    local session = {
        UIManager = UIManager,
        reader = reader,
        output = output,
        finish = finish,
        ReaderUI = ReaderUI,
        Notebook = Notebook,
        InputDialog = InputDialog,
        MultiConfirmBox = MultiConfirmBox,
        screen = screen,
        rotation = rotation,
        history = history,
        initial_chats = initial_chats,
        document_path = document_path,
        answer = answer,
        quote = quote,
        restoreStorage = restoreStorage,
        run = run,
        openAnswer = openAnswer,
        openSave = openSave,
        getTitleEditor = getTitleEditor,
        openHistory = openHistory,
        openNotebook = openNotebook,
        rotate = rotate,
        saveTitle = saveTitle,
        tapButton = tapButton,
    }
    checkEditors(session)
end
