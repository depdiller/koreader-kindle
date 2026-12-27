local ActionMenu = require("koassistant_ui.action_menu")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local _ = require("koassistant_gettext")
local logger = require("logger")

local safeClose = require("koassistant.storage.browser.close")
local pinButton = require("koassistant.storage.browser.pin")

local Options = {}

local function describe(chat)
    local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
    local model = chat.model or "Unknown"
    local msg_count = #(chat.messages or {})

    return {
        _("Date:") .. " " .. date_str,
        _("Model:") .. " " .. model,
        _("Messages:") .. " " .. tostring(msg_count),
    }
end

local function formatTags(chat)
    -- Format tags for display
    local tags_display = ""
    if chat.tags and #chat.tags > 0 then
        local tag_strs = {}
        for _idx, t in ipairs(chat.tags) do
            table.insert(tag_strs, "#" .. t)
        end
        tags_display = table.concat(tag_strs, " ")
    end
    return tags_display
end

function Options:showChatOptions(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
    local Notification = require("ui/widget/notification")
    logger.info("KOAssistant: showChatOptions - self.current_menu = " .. tostring(self.current_menu))
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)
    self.current_options_dialog = nil

    if not chat or not chat.id then
        UIManager:show(InfoMessage:new{
            text = _("Error: Cannot load chat data."),
            timeout = 2,
        })
        return
    end

    -- IMPORTANT: Always reload chat from disk to get the latest version
    -- This prevents using stale cached data if the chat was modified elsewhere
    local fresh_chat = chat_history_manager:getChatById(document_path, chat.id)
    if fresh_chat then
        logger.info("ChatHistoryDialog: Reloaded fresh chat data for id: " .. chat.id)
        chat = fresh_chat
    else
        logger.warn("ChatHistoryDialog: Could not reload chat, using cached version")
    end

    local details = describe(chat)

    local self_ref = self
    local dialog
    -- Capture the current menu reference NOW, before any callbacks run
    -- This ensures we can close it later even if self.current_menu changes
    local menu_to_close = self.current_menu

    local function closeOptions()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
    end

    local tags_display = formatTags(chat)

    local buttons = {
        {
            {
                text = _("Continue Chat"),
                callback = function()
                    closeOptions()
                    self_ref:continueChat(ui, document_path, chat, chat_history_manager, config, on_list_changed)
                end,
            },
            {
                text = _("Rename"),
                callback = function()
                    closeOptions()
                    self_ref:showRenameDialog(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
                end,
            },
        },
        {
            {
                text = _("Tags") .. (tags_display ~= "" and ": " .. tags_display or ""),
                callback = function()
                    closeOptions()
                    self_ref:showTagsManager(ui, document_path, chat, chat_history_manager, config, document, nav_context, on_list_changed)
                end,
            },
            {
                text = _("Export"),
                callback = function()
                    closeOptions()
                    self_ref:showExportOptions(document_path, chat.id, chat_history_manager, config)
                end,
            },
        },
    }

    -- Add Star / Pin row
    table.insert(buttons, {
        {
            text = chat.starred and _("Unstar") or _("Star"),
            callback = function()
                closeOptions()
                if chat.starred then
                    chat_history_manager:unstarChat(document_path, chat.id)
                    UIManager:show(Notification:new{
                        text = _("Chat unstarred"),
                        timeout = 2,
                    })
                else
                    chat_history_manager:starChat(document_path, chat.id)
                    UIManager:show(Notification:new{
                        text = _("Chat starred"),
                        timeout = 2,
                    })
                end
                -- Refresh chat list to update star indicator
                if on_list_changed then
                    on_list_changed()
                elseif document then
                    self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                end
            end,
        },
        pinButton(chat, document_path, Notification, closeOptions),
    })

    local actions = {}
    if document_path ~= "__GENERAL_CHATS__" and document_path ~= "__MULTI_BOOK_CHATS__" then
        table.insert(actions, {
            text = _("Open Book"),
            callback = function()
                closeOptions()
                safeClose(self_ref.current_menu)
                self_ref.current_menu = nil
                local ReaderUI = require("apps/reader/readerui")
                ReaderUI:showReader(document_path)
            end,
        })
    end
    table.insert(actions, {
        text = _("Delete Chat"),
        callback = function()
            closeOptions()
            self_ref:confirmDeleteWithClose(ui, document_path, chat.id, chat_history_manager,
                config, document, nav_context, menu_to_close, on_list_changed)
        end,
    })
    table.insert(buttons, actions)
    table.insert(buttons, { { text = _("Close"), callback = closeOptions } })

    dialog = ActionMenu.titledDialog({
        title = chat.title or _("Untitled Chat"),
        buttons = buttons,
    }, details)

    self.current_options_dialog = dialog
    UIManager:show(dialog)
end

return Options
