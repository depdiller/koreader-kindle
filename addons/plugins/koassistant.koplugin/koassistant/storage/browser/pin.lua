local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local InputDialog = require("ui/widget/inputdialog")
local MessageHistory = require("koassistant_message_history")

local function lastExchange(chat)
    local messages = chat.messages or {}
    for i = #messages, 1, -1 do
        local response = messages[i]
        if response.role == "assistant" and response.content then
            for j = i - 1, 1, -1 do
                local message = messages[j]
                if message.role == "user" and not message.is_context then
                    return response.content, message.content or ""
                end
            end
            return response.content, ""
        end
    end
    return "", ""
end

local function findPin(manager, path, response)
    if response == "" then return end
    for _, pin in ipairs(manager.getPinnedForDocument(path)) do
        local text = pin.result or ""
        if text:sub(-1) == "\n" then text = text:sub(1, -2) end
        if text == response then return pin end
    end
end

local function namePin(PinnedManager, Notification, document_path, chat, last_response, last_prompt)
    -- Show naming dialog before pinning
    local default_name = chat.title or chat.prompt_action or ""
    local pin_name_dialog
    pin_name_dialog = InputDialog:new{
        title = _("Pin as Artifact"),
        input = default_name,
        input_hint = _("Enter a name for this artifact"),
        input_type = "text",
        allow_newline = false,
        buttons = {{
            {
                text = _("Cancel"),
                id = "close",
                callback = function()
                    UIManager:close(pin_name_dialog)
                end,
            },
            {
                text = _("Pin"),
                is_enter_default = true,
                callback = function()
                    local name = pin_name_dialog:getInputText()
                    UIManager:close(pin_name_dialog)
                    if name and name ~= "" then
                        name = name:sub(1, 80)
                    else
                        name = default_name ~= "" and default_name or _("Chat")
                    end
                    local sent_sources = MessageHistory:fromSavedMessages(chat.messages):getBookSources()
                    local entry = {
                        id = PinnedManager.generateId(),
                        name = name,
                        action_id = chat.prompt_action or "chat",
                        action_text = chat.prompt_action or _("Chat"),
                        result = last_response,
                        sent_book_sources = #sent_sources > 0 and sent_sources or nil,
                        user_prompt = last_prompt,
                        timestamp = os.time(),
                        model = chat.model or "",
                        context_type = document_path == "__MULTI_BOOK_CHATS__" and "multi_book"
                                       or (document_path == "__GENERAL_CHATS__" and "general" or "book"),
                        book_title = chat.book_title,
                        book_author = chat.book_author,
                        document_path = document_path,
                    }
                    if PinnedManager.addPin(document_path, entry) then
                        UIManager:show(Notification:new{
                            text = _("Pinned to Artifacts"),
                            timeout = 2,
                        })
                    else
                        UIManager:show(Notification:new{
                            text = _("Failed to pin"),
                            timeout = 2,
                        })
                    end
                end,
            },
        }},
    }
    UIManager:show(pin_name_dialog)
    pin_name_dialog:onShowKeyboard()
end

return function(chat, document_path, Notification, closeOptions)
    return {
        text_func = function()
            local manager = require("koassistant_pinned_manager")
            if findPin(manager, document_path, lastExchange(chat)) then
                return _("Unpin from Artifacts")
            end
            return _("Pin Last Response as Artifact")
        end,
        callback = function()
            closeOptions()
            local response, prompt = lastExchange(chat)
            if response == "" then
                UIManager:show(Notification:new{ text = _("No response to pin"), timeout = 2 })
                return
            end
            local manager = require("koassistant_pinned_manager")
            local pin = findPin(manager, document_path, response)
            if pin and pin.id then
                if manager.removePin(document_path, pin.id) then
                    UIManager:show(Notification:new{ text = _("Unpinned from Artifacts"), timeout = 2 })
                end
            else
                namePin(manager, Notification, document_path, chat, response, prompt)
            end
        end,
    }
end
