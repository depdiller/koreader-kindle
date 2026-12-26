local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local PinnedManager = require("koassistant_pinned_manager")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local util = require("util")

local ChatActions = {}

local function notify(text)
    UIManager:show(Notification:new{ text = text, timeout = 2 })
end

function ChatActions.showTags(owner, document_path, chat_id, history, navigation, draft)
    local chat = history:getChatById(document_path, chat_id)
    if not chat then
        notify(_("Chat not found"))
        return
    end

    local menu
    local function changeTag(tag, removing)
        local success
        if removing then
            success = history:removeTagFromChat(document_path, chat_id, tag)
        else
            success = history:addTagToChat(document_path, chat_id, tag)
        end
        if UIManager:isWidgetShown(menu) then
            UIManager:close(menu)
            ChatActions.showTags(owner, document_path, chat_id, history, navigation)
        end
        if removing then
            notify(success and T(_("Removed tag: %1"), tag) or _("Failed to remove tag"))
        else
            notify(success and T(_("Added tag: %1"), tag) or _("Failed to add tag"))
        end
    end

    local function showNewTag(state)
        ActionMenu.showTextPrompt(owner, {
            title = _("New Tag"),
            hint = _("Enter tag name"),
            cancel_text = _("Cancel"),
            confirm_text = _("Add"),
            confirm_on_enter = true,
            confirm = function(owner_ignored, raw_tag)
                local tag = raw_tag:match("^%s*#?%s*(.-)%s*$")
                if tag ~= "" then changeTag(tag, false) end
            end,
            reopen = function(new_owner, new_state)
                ChatActions.showTags(new_owner, document_path, chat_id, history, navigation, new_state)
            end,
        }, state, menu)
    end
    local rows = {}
    local function addRow(text, callback)
        rows[#rows + 1] = { { text = text, enabled = callback ~= nil, callback = callback } }
    end
    local current = {}
    local tags = chat.tags or {}
    if #tags > 0 then addRow(_("Current tags:")) end
    for _, tag in ipairs(tags) do
        current[tag] = true
        addRow("#" .. tag .. " ✕", function() changeTag(tag, true) end)
    end
    local remaining = 5
    for index, tag in ipairs(history:getAllTags()) do
        if remaining == 0 then break end
        if not current[tag] then
            if remaining == 5 then addRow(_("Add existing tag:")) end
            addRow("#" .. tag, function() changeTag(tag, false) end)
            remaining = remaining - 1
        end
    end
    addRow(_("+ Add new tag"), function() showNewTag() end)
    addRow(_("Done"), function()
        UIManager:close(menu)
        if navigation then navigation.done(chat) end
    end)

    menu = ButtonDialog:new{ title = _("Manage Tags"), buttons = rows }
    if owner then
        menu._assistant_reopen = function(new_owner)
            ChatActions.showTags(new_owner, document_path, chat_id, history, navigation)
        end
        owner:showOwnedMenu(menu)
    else
        UIManager:show(menu)
    end
    if navigation then navigation.show(menu) end
    if draft then showNewTag(draft) end
end

local function getLastAnswer(history)
    local messages = history:getMessages()
    for i = #messages, 1, -1 do
        local message = messages[i]
        if message.role == "assistant" and message.content and message.content ~= "" then
            for j = i - 1, 1, -1 do
                local prompt = messages[j]
                if prompt.role == "user" and not prompt.is_context then
                    return message.content, prompt.content or ""
                end
            end
            return message.content, ""
        end
    end
end

function ChatActions.getPinState(document_path, history)
    local answer = getLastAnswer(history)
    if not answer then return false end
    for _, pin in ipairs(PinnedManager.getPinnedForDocument(document_path)) do
        if pin.result == answer or pin.result == answer .. "\n" then return true, pin.id end
    end
    return false
end

function ChatActions.togglePin(owner, document_path, history, book)
    local answer, prompt = getLastAnswer(history)
    if not answer then
        notify(_("No response to pin"))
        return
    end

    local pinned, pin_id = ChatActions.getPinState(document_path, history)
    if pinned then
        local success = PinnedManager.removePin(document_path, pin_id)
        notify(success and _("Unpinned from Artifacts") or _("Failed to unpin"))
        return
    end

    ActionMenu.showTextPrompt(owner, {
        title = _("Pin as Artifact"),
        text = history:getPinTitle(),
        hint = _("Enter a name for this artifact"),
        cancel_text = _("Cancel"),
        confirm_text = _("Pin"),
        confirm_on_enter = true,
        validate = function(name)
            if name:find("%S") then return true end
            UIManager:show(InfoMessage:new{ text = _("Please enter a name."), timeout = 2 })
        end,
        confirm = function(owner_ignored, name)
            local context_type = document_path == PinnedManager.GENERAL_KEY and "general"
                or document_path == PinnedManager.MULTI_BOOK_KEY and "multi_book" or "book"
            local chars = util.splitToChars(name)
            local sent_sources = history:getBookSources()
            local entry = {
                id = PinnedManager.generateId(),
                name = table.concat(chars, "", 1, math.min(80, #chars)),
                action_id = history.prompt_action or "chat",
                action_text = history.prompt_action or _("Chat"),
                result = answer,
                sent_book_sources = #sent_sources > 0 and sent_sources or nil,
                user_prompt = prompt,
                timestamp = os.time(),
                model = history:getModel() or "",
                context_type = context_type,
                book_title = book and book.title,
                book_author = book and book.author,
                document_path = document_path,
            }
            local success = PinnedManager.addPin(document_path, entry)
            notify(success and _("Pinned to Artifacts") or _("Failed to pin"))
        end,
    })
end

function ChatActions.getStarState(document_path, chat_id, history)
    if not chat_id then return false end
    local chat = history:getChatById(document_path, chat_id)
    return chat and chat.starred == true or false
end

function ChatActions.toggleStar(document_path, chat_id, history)
    if ChatActions.getStarState(document_path, chat_id, history) then
        local success = history:unstarChat(document_path, chat_id)
        notify(success and _("Chat unstarred") or _("Failed to unstar chat"))
    else
        local success = history:starChat(document_path, chat_id)
        notify(success and _("Chat starred") or _("Failed to star chat"))
    end
end

function ChatActions.chooseExportFolder(owner, on_confirm)
    local Device = require("device")
    local DataStorage = require("datastorage")
    local path = G_reader_settings:readSetting("home_dir") or Device.home_dir or DataStorage:getDataDir()
    ActionMenu.showPathChooser(owner, {
        title = _("Select Export Directory"),
        path = path,
        onConfirm = on_confirm,
    })
end

function ChatActions.saveExport(text, directory, spec, skip_book_title)
    local path, err = require("koassistant_export").saveChatToFile(text, directory, spec, skip_book_title)
    if path then
        UIManager:show(InfoMessage:new{ text = T(_("Saved to:\n%1"), path), timeout = 4 })
    else
        UIManager:show(InfoMessage:new{ text = T(_("Failed to save: %1"), err or "Unknown error"), timeout = 3 })
    end
end

return ChatActions
