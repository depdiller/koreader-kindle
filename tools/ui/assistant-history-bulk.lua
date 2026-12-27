local ConfirmBox = require("ui/widget/confirmbox")
local Device = require("device")
local DocSettings = require("docsettings")
local DataStorage = require("datastorage")
local Event = require("ui/event")
local Geom = require("ui/geometry")
local LuaSettings = require("luasettings")
local UIManager = require("ui/uimanager")
local lfs = require("libs/libkoreader-lfs")
local time = require("ui/time")

local function tap(button)
    local box = assert(button.dimen)
    UIManager:sendEvent(Event:new("Gesture", {
        ges = "tap",
        pos = Geom:new{ x = box.x + math.floor(box.w / 2), y = box.y + math.floor(box.h / 2) },
        time = time.now(),
    }))
    UIManager:forceRePaint()
end

local function tapText(buttons, label)
    for _, row in ipairs(buttons.buttons_layout) do
        for _, button in ipairs(row) do
            if button.text == label then
                tap(button)
                return
            end
        end
    end
    error("Missing button: " .. label)
end

local function confirm(label)
    local dialog = UIManager:getTopmostVisibleWidget()
    assert(getmetatable(dialog) == ConfirmBox, "Delete did not show a confirmation")
    tapText(dialog.movable[1][1][3], label)
end

local function savedChat(path, id)
    return {
        id = id,
        document_path = path,
        title = id,
        timestamp = os.time(),
        messages = { { role = "assistant", content = "A stored answer" } },
    }
end

local assets = os.getenv("KINDLE_UI_DIR") or debug.getinfo(1, "S").source:match("^@(.+)/") or "."
local dir = assets .. "/assistant-history-bulk/"
local cases = {
    dofile(dir .. "book-delete.lua"),
    dofile(dir .. "book-retry.lua"),
    dofile(dir .. "global-retry.lua"),
    dofile(dir .. "general-retry.lua"),
    dofile(dir .. "settings-retry.lua"),
    dofile(dir .. "legacy-retry.lua"),
}

return function(reader, output, finish)
    local History = require("koassistant_chat_history_manager")
    local Browser = require("koassistant_chat_history_dialog")
    local translate = require("koassistant_gettext")
    local root = output .. "/chat-bulk"
    local open_book = reader.document.file
    local second_book = root .. "/Second book.txt"
    local settings = reader.doc_settings
    local original_chats = settings:readSetting("koassistant_chats")
    local original_version = G_reader_settings:readSetting("chat_storage_version")
    local original_index = G_reader_settings:readSetting("koassistant_chat_index")
    local last_opened = LuaSettings:open(DataStorage:getSettingsDir() .. "/koassistant_last_opened.lua")
    local original_recent = last_opened:readSetting("last_opened")
    local original_index_validated = Browser._session_chat_index_validated
    local originals = {}
    local errors = {}
    local history
    for widget in UIManager:topdown_widgets_iter() do originals[widget] = true end

    local function closeHistory()
        Browser:closeAllDialogs()
        local closing = {}
        for widget in UIManager:topdown_widgets_iter() do
            if not originals[widget] then closing[#closing + 1] = widget end
        end
        for _, widget in ipairs(closing) do
            if UIManager:isWidgetShown(widget) then UIManager:close(widget) end
        end
    end

    local function showHistory(document_path)
        Browser:showChatHistoryBrowser(reader, document_path, history, { features = {} })
        UIManager:forceRePaint()
        return assert(Browser.current_menu)
    end

    local function openMenuAction(menu, label)
        tap(menu.title_bar.left_button)
        local options = assert(Browser.current_options_dialog)
        tapText(options.buttontable, translate(label))
        return UIManager:getTopmostVisibleWidget()
    end

    local function saved(id, path)
        return history:getChatById(path or open_book, id)
    end

    local function withWriteFailure(book_path, action)
        local flush = DocSettings.flush
        local write_attempts = 0
        DocSettings.flush = function(self, data, ...)
            if self.data.doc_path == book_path then
                write_attempts = write_attempts + 1
                return nil
            end
            return flush(self, data, ...)
        end
        local ok, err = xpcall(action, debug.traceback)
        DocSettings.flush = flush
        assert(ok, err)
        assert(write_attempts == 1, "The fixture did not intercept one write to the selected book")
    end

    local function partialNotice()
        local notice = UIManager:getTopmostVisibleWidget()
        assert(notice.text and notice.text:find(translate("Some chats could not be deleted. Try again."), 1, true)
            and notice.icon == "notice-warning", "Partial Delete all did not explain that chats remain")
        return notice
    end

    local ok, err = xpcall(function()
        assert(lfs.mkdir(root))
        local book = assert(io.open(second_book, "w"))
        book:write("Second book for the isolated History scenario")
        book:close()
        G_reader_settings:saveSetting("chat_storage_version", 2)
        G_reader_settings:saveSetting("koassistant_chat_index", {})
        settings:saveSetting("koassistant_chats", {})
        assert(settings:flush())
        history = History:new()
        history.CHAT_DIR = root .. "/legacy"
        history.GENERAL_CHAT_FILE = root .. "/general.lua"
        history.MULTI_BOOK_CHAT_FILE = root .. "/multi.lua"
        local session = {
            Device = Device,
            UIManager = UIManager,
            lfs = lfs,
            tapText = tapText,
            confirm = confirm,
            savedChat = savedChat,
            reader = reader,
            output = output,
            History = History,
            Browser = Browser,
            translate = translate,
            open_book = open_book,
            second_book = second_book,
            history = history,
            closeHistory = closeHistory,
            showHistory = showHistory,
            openMenuAction = openMenuAction,
            saved = saved,
            withWriteFailure = withWriteFailure,
            partialNotice = partialNotice,
        }

        for _, run in ipairs(cases) do
            local passed, failure = xpcall(function() run(session) end, debug.traceback)
            if not passed then errors[#errors + 1] = failure end
            closeHistory()
            settings:saveSetting("koassistant_chats", {})
            assert(settings:flush())
            G_reader_settings:saveSetting("koassistant_chat_index", {})
        end
    end, debug.traceback)
    if not ok then errors[#errors + 1] = err end
    closeHistory()
    settings:saveSetting("koassistant_chats", original_chats)
    G_reader_settings:saveSetting("chat_storage_version", original_version)
    G_reader_settings:saveSetting("koassistant_chat_index", original_index)
    last_opened:saveSetting("last_opened", original_recent):flush()
    Browser._session_chat_index_validated = original_index_validated
    reader:saveSettings()
    finish(#errors == 0, table.concat(errors, "\n"))
end
