local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Screen = Device.screen
local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")
local logger = require("logger")
local T = require("ffi/util").template

local safeClose = require("koassistant.storage.browser.close")

local DocumentChats = {}

function DocumentChats:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    nav_context = nav_context or {}
    nav_context.level = "chats"
    nav_context.current_document = document

    local chats = chat_history_manager:getChatsUnified(ui, document.path)

    if #chats == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No saved chats found for this document"),
            timeout = 2,
        })
        return
    end

    local menu_items = {}
    local self_ref = self

    for i, chat in ipairs(chats) do
        logger.info("Chat " .. i .. " ID: " .. (chat.id or "unknown") .. " - " .. (chat.title or "Untitled"))

        local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
        local title = chat.title or "Untitled"
        local model = chat.model or "Unknown"
        -- Shorten model name for display (strip date suffix)
        local short_model = model:gsub("%-20%d%d%d%d%d%d$", "")
        local msg_count = #(chat.messages or {})

        local preview = ""
        for msg_idx, msg in ipairs(chat.messages or {}) do
            if msg.role == "user" and not msg.is_context then
                local content = msg.content or ""
                preview = content:sub(1, 30)
                if #content > 30 then
                    preview = preview .. "..."
                end
                break
            end
        end

        -- Capture chat in closure
        local captured_chat = chat
        -- Add star prefix for starred chats
        local star_prefix = chat.starred and "\u{2605} " or ""
        -- Add chat emoji to level 2 items
        local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
        local chat_display = Constants.getEmojiText("\u{1F4AC}", star_prefix .. title .. " \u{00B7} " .. date_str, enable_emoji)

        table.insert(menu_items, {
            text = chat_display,
            -- Compact format: "model • count" (no "messages" text)
            mandatory = short_model .. " • " .. msg_count,
            mandatory_dim = true,
            help_text = preview,
            callback = function()
                logger.info("Chat selected: " .. (captured_chat.id or "unknown") .. " - " .. (captured_chat.title or "Untitled"))
                self_ref:showChatOptions(ui, document.path, captured_chat, chat_history_manager, config, document, nav_context, function()
                    self_ref:showChatsForDocument(ui, document, chat_history_manager, config, nav_context)
                end)
            end,
        })
    end

    local chat_menu
    chat_menu = Menu:new{
        title = T(_("Chats: %1"), document.title),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = "appbar.menu",
        items_per_page = 8,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        items_font_size = 18,
        items_mandatory_font_size = 14,
        align_baselines = false,
        with_dots = false,
        onLeftButtonTap = function()
            self_ref:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context)
        end,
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
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config, nav_context)
        end,
        close_callback = function()
            if self_ref.current_menu == chat_menu then
                self_ref.current_menu = nil
            end
        end,
    }

    -- Enable the return button by populating paths table
    -- This must be done after creation but before showing
    chat_menu.paths = chat_menu.paths or {}
    table.insert(chat_menu.paths, true)

    -- Force the return button to be visible and enabled
    -- The button starts hidden and disabled by default in Menu:init()
    -- We need to both show() it and enableDisable(true) after setting paths
    if chat_menu.page_return_arrow then
        chat_menu.page_return_arrow:show()
        chat_menu.page_return_arrow:enableDisable(true)
        logger.info("Chat history: Return arrow button shown and enabled")
    else
        logger.warn("Chat history: page_return_arrow not found")
    end

    self.current_menu = chat_menu
    logger.info("KOAssistant: Set current_menu to " .. tostring(chat_menu))
    UIManager:show(chat_menu)
end

return DocumentChats
