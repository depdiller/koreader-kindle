local controls = ...
local Device = controls.Device
local Event = controls.Event
local UIManager = controls.UIManager
local tapButton = controls.tapButton
local replaceQuery = controls.replaceQuery
local dir = controls.dir

local checkStar = dofile(dir .. "star.lua")
local checkTags = dofile(dir .. "tags.lua")
local checkPin = dofile(dir .. "pin.lua")
local checkExport = dofile(dir .. "export-folder.lua")
local checkFolderActions = dofile(dir .. "export-folder-actions.lua")
local checkHistoryTags = dofile(dir .. "history-tags.lua")

return function(reader, output, finish)
    local Dialogs = require("koassistant_dialogs")
    local History = require("koassistant_chat_history_manager")
    local HistoryDialog = require("koassistant_chat_history_dialog")
    local InputDialog = require("ui/widget/inputdialog")
    local PathChooser = require("ui/widget/pathchooser")
    local Pins = require("koassistant_pinned_manager")
    local screen = Device.screen
    local rotation = screen:getRotationMode()
    local document = reader.document.file
    local answer = "Fixture answer for Chat actions."
    local history = History:new()
    local storage_version = G_reader_settings:readSetting("chat_storage_version")
    local initial_widgets = {}
    local failures = {}
    local index = 0
    local restore_query
    local nextCase
    for widget in UIManager:topdown_widgets_iter() do initial_widgets[widget] = true end

    local function step(callback)
        local ok, err = xpcall(callback, debug.traceback)
        if not ok then
            failures[#failures + 1] = err
            nextCase()
        end
    end

    local function buttonByText(dialog, label)
        local buttons = dialog.button_table or dialog.buttontable
        for _, row in ipairs(buttons.buttons_layout) do
            for _, button in ipairs(row) do
                if button.text == label then return button end
            end
        end
        error("Missing button: " .. label)
    end

    local function findWindow(matches)
        for widget in UIManager:topdown_widgets_iter() do
            if matches(widget) then return widget end
        end
    end

    local function titleEditor(title)
        return assert(findWindow(function(widget)
            return getmetatable(widget) == InputDialog and widget.title == title
        end), "Missing editor: " .. title)
    end

    local function tapMore(viewer, button_id)
        tapButton(assert(viewer.button_table:getButtonById("chat_actions")))
        tapButton(assert(viewer._actions_menu:getButtonById(button_id)))
    end

    local function pinStar(viewer, id)
        tapMore(viewer, "pin_star")
        local button = assert(viewer._actions_menu:getButtonById(id))
        tapButton(button)
        return button.text
    end

    local function removeNotice(viewer)
        local top = UIManager:getTopmostVisibleWidget()
        if top ~= viewer and top.timeout then UIManager:close(top) end
    end

    local function save(viewer, title)
        tapButton(assert(viewer.button_table:getButtonById("save_destinations")))
        if viewer._actions_menu then tapButton(assert(viewer._actions_menu:getButtonById("save_chat"))) end
        local editor = titleEditor("Save Chat")
        editor:setInputText(title, true)
        tapButton(buttonByText(editor, "Save"))
        removeNotice(viewer)
        return assert(viewer.original_history.chat_id)
    end

    local function rotate(callback, currentViewer)
        local target = (screen:getRotationMode() + 1) % 4
        UIManager:broadcastEvent(Event:new("SetRotationMode", target))
        UIManager:scheduleIn(0.3, function()
            step(function()
                UIManager:forceRePaint()
                callback(assert(currentViewer and currentViewer() or _G.ActiveChatViewer))
            end)
        end)
    end

    local function openExport(owner, destination)
        tapMore(owner, "export_chat")
        tapButton(buttonByText(assert(owner._actions_menu), "Reply only"))
        local chooser = UIManager:getTopmostVisibleWidget()
        assert(getmetatable(chooser) == PathChooser, "Export did not open a folder chooser")
        chooser:changeToPath(destination)
        return chooser
    end

    local session = {
        UIManager = UIManager,
        tapButton = tapButton,
        reader = reader,
        output = output,
        HistoryDialog = HistoryDialog,
        Pins = Pins,
        screen = screen,
        document = document,
        answer = answer,
        history = history,
        step = step,
        buttonByText = buttonByText,
        findWindow = findWindow,
        titleEditor = titleEditor,
        tapMore = tapMore,
        pinStar = pinStar,
        removeNotice = removeNotice,
        save = save,
        rotate = rotate,
        openExport = openExport,
    }

    local cases = {
        checkStar,
        checkTags,
        checkPin,
        checkExport,
        checkFolderActions,
        checkHistoryTags,
    }

    nextCase = function()
        if restore_query then
            restore_query()
            restore_query = nil
        end
        local closing = {}
        for widget in UIManager:topdown_widgets_iter() do
            if not initial_widgets[widget] then closing[#closing + 1] = widget end
        end
        for _, widget in ipairs(closing) do
            if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
        end
        if screen:getRotationMode() ~= rotation then
            UIManager:broadcastEvent(Event:new("SetRotationMode", rotation))
        end
        G_reader_settings:saveSetting("chat_storage_version", storage_version)
        index = index + 1
        local current = cases[index]
        if not current then
            finish(#failures == 0, table.concat(failures, "\n"))
            return
        end
        UIManager:scheduleIn(0.4, function()
            step(function()
                restore_query = replaceQuery(function(_, _, callback) callback(true, answer) end)
                local composer = Dialogs.showChatGPTDialog(reader, "Original passage", { features = {
                    _focused_composer = true, auto_save_all_chats = false,
                    export_content = "ask", export_save_directory = "ask",
                } }, nil, reader.koassistant)
                composer:setInputText("Question about the passage", true)
                composer.button_table:getButtonById("send").callback()
                UIManager:scheduleIn(0.3, function()
                    step(function()
                        restore_query()
                        restore_query = nil
                        UIManager:forceRePaint()
                        current(session, assert(_G.ActiveChatViewer), nextCase)
                    end)
                end)
            end)
        end)
    end
    nextCase()
end
