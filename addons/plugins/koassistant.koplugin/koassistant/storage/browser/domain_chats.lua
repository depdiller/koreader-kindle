local Device = require("device")
local UIManager = require("ui/uimanager")
local Screen = Device.screen
local _ = require("koassistant_gettext")

local safeClose = require("koassistant.storage.browser.close")

local DomainChats = {}

-- Show chats for a specific domain
function DomainChats:showChatsForDomain(ui, domain_key, chats, all_domains, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get display name
    local domain_name
    if domain_key == "untagged" then
        domain_name = _("Untagged")
    elseif all_domains[domain_key] then
        domain_name = all_domains[domain_key].name
    else
        domain_name = domain_key
    end

    local menu_items = {}
    local self_ref = self

    for idx, chat_entry in ipairs(chats) do
        local chat = chat_entry.chat
        local document_path = chat_entry.document_path

        local title = chat.title or _("Untitled Chat")
        local date_str = chat.timestamp and os.date("%Y-%m-%d", chat.timestamp) or ""
        local msg_count = chat.messages and #chat.messages or 0

        -- Show book info if available
        local book_info = ""
        if chat.book_title then
            book_info = chat.book_title
            if chat.book_author and chat.book_author ~= "" then
                book_info = book_info .. " • " .. chat.book_author
            end
        elseif document_path == "__GENERAL_CHATS__" then
            book_info = _("General Chat")
        elseif document_path == "__MULTI_BOOK_CHATS__" then
            book_info = _("Multi-Book Chat")
        end

        local right_text = date_str .. " • " .. msg_count .. " " .. (msg_count == 1 and _("msg") or _("msgs"))

        table.insert(menu_items, {
            text = title,
            info = book_info ~= "" and book_info or nil,
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Build a document object for compatibility with existing functions
                local doc = {
                    path = document_path,
                    title = chat.book_title
                        or (document_path == "__GENERAL_CHATS__" and _("General AI Chats"))
                        or (document_path == "__MULTI_BOOK_CHATS__" and _("Multi-Book Chats"))
                        or domain_name,
                    author = chat.book_author,
                }
                self_ref:showChatOptions(ui, document_path, chat, chat_history_manager, config, doc, nil, function()
                    -- Refresh domain chats list (re-fetch to get updated star state)
                    local fresh_chats = chat_history_manager:getChatsByDomain()
                    local domain_chats = fresh_chats[domain_key] or {}
                    self_ref:showChatsForDomain(ui, domain_key, domain_chats, all_domains, chat_history_manager, config)
                end)
            end
        })
    end

    local Menu = require("ui/widget/menu")
    local chat_menu
    chat_menu = Menu:new{
        title = domain_name .. " (" .. #chats .. ")",
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            safeClose(chat_menu)
            self_ref.current_menu = nil
            self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
        end,
        close_callback = function()
            if self_ref.current_menu == chat_menu then
                self_ref.current_menu = nil
            end
        end,
    }

    -- Enable return button
    chat_menu.paths = chat_menu.paths or {}
    table.insert(chat_menu.paths, true)
    if chat_menu.page_return_arrow then
        chat_menu.page_return_arrow:show()
        chat_menu.page_return_arrow:enableDisable(true)
    end

    self.current_menu = chat_menu
    UIManager:show(chat_menu)
end

return DomainChats
