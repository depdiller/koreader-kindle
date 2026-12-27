local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Screen = Device.screen
local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")
local logger = require("logger")

local safeClose = require("koassistant.storage.browser.close")

return function(ChatHistoryDialog)
    local Documents = {}

    local function documentRows(self, ui, chat_history_manager, config, nav_context, documents)
        -- Create menu items for each document
        local menu_items = {}
        local self_ref = self  -- Capture self for callbacks

        -- Add virtual "Starred" folder at top if any starred chats exist
        local starred_count = chat_history_manager:getStarredChatCount()
        if starred_count > 0 then
            local enable_emoji_starred = config and config.features and config.features.enable_emoji_icons == true
            table.insert(menu_items, {
                text = Constants.getEmojiText("\u{2B50}", _("Starred"), enable_emoji_starred),
                mandatory = tostring(starred_count) .. " " .. (starred_count == 1 and _("chat") or _("chats")),
                mandatory_dim = true,
                help_text = _("Chats you've marked as favorites"),
                callback = function()
                    if self_ref.current_menu then
                        nav_context.documents_page = self_ref.current_menu.page
                    end
                    self_ref:showStarredChats(ui, chat_history_manager, config, nav_context)
                end,
            })
        end

        logger.info("Chat history: Creating menu items for " .. #documents .. " documents")

        for doc_idx, doc in ipairs(documents) do
            logger.info("Chat history: Document - title: " .. (doc.title or "nil") .. ", author: " .. (doc.author or "nil"))

            local chats = chat_history_manager:getChatsUnified(ui, doc.path)
            local chat_count = #chats

            local latest_timestamp = 0
            for chat_idx, chat in ipairs(chats) do
                if chat.timestamp and chat.timestamp > latest_timestamp then
                    latest_timestamp = chat.timestamp
                end
            end

            local date_str = latest_timestamp > 0 and os.date("%Y-%m-%d", latest_timestamp) or _("Unknown")

            local display_text = doc.title
            if doc.author and doc.author ~= "" then
                display_text = display_text .. " • " .. doc.author
            end

            -- Emoji icons gated behind enable_emoji_icons setting (default off for device compatibility)
            local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
            if doc.path == "__GENERAL_CHATS__" then
                display_text = Constants.getEmojiText("💬", display_text, enable_emoji)
            elseif doc.path == "__MULTI_BOOK_CHATS__" then
                display_text = Constants.getEmojiText("📚", display_text, enable_emoji)
            else
                display_text = Constants.getEmojiText("📖", display_text, enable_emoji)
            end

            local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

            -- Capture doc in closure
            local captured_doc = doc

            -- Determine help text based on document type
            local help_text
            if doc.path == "__GENERAL_CHATS__" then
                help_text = _("AI conversations without book context")
            elseif doc.path == "__MULTI_BOOK_CHATS__" then
                help_text = _("Comparisons and analyses across multiple books")
            else
                help_text = doc.path
            end

            table.insert(menu_items, {
                text = display_text,
                mandatory = right_text,
                mandatory_dim = true,
                help_text = help_text,
                callback = function()
                    logger.info("Document selected: " .. captured_doc.title)
                    -- Save document list page for back navigation
                    if self_ref.current_menu then
                        nav_context.documents_page = self_ref.current_menu.page
                    end
                    -- Target function handles closing current_menu
                    self_ref:showChatsForDocument(ui, captured_doc, chat_history_manager, config, nav_context)
                end,
                hold_callback = function()
                    self_ref:showDocumentHoldOptions(ui, captured_doc, chat_history_manager, config, nav_context)
                end,
            })
        end
        return menu_items
    end

    function Documents:showChatHistoryBrowser(ui, current_document_path, chat_history_manager, config, nav_context, quiet_empty)
        -- Close any existing menu first
        safeClose(self.current_menu)
        self.current_menu = nil

        -- Lazy chat index validation: run once per session on first browser open
        if not ChatHistoryDialog._session_chat_index_validated then
            local info = InfoMessage:new{ text = _("Validating chat index…") }
            UIManager:show(info)
            UIManager:forceRePaint()
            chat_history_manager:validateChatIndex()
            ChatHistoryDialog._session_chat_index_validated = true
            UIManager:close(info)
        end

        -- Initialize navigation context if not provided
        nav_context = nav_context or {
            level = "documents",
            came_from_document = current_document_path ~= nil,
            initial_document = current_document_path
        }

        -- Get all documents that have chats
        local documents = chat_history_manager:getAllDocumentsUnified(ui)

        if #documents == 0 then
            if not quiet_empty then
                UIManager:show(InfoMessage:new{ text = _("No saved chats found"), timeout = 2 })
            end
            return
        end

        -- Check if we should directly show chats for the current document
        if current_document_path then
            for idx, doc in ipairs(documents) do
                if doc.path == current_document_path then
                    self:showChatsForDocument(ui, doc, chat_history_manager, config, nav_context)
                    return
                end
            end
        end

        local self_ref = self
        local menu_items = documentRows(self, ui, chat_history_manager, config, nav_context, documents)

        local document_menu = Menu:new{
            title = _("Chat History"),
            item_table = menu_items,
            is_borderless = true,
            is_popout = false,
            width = Screen:getWidth(),
            height = Screen:getHeight(),
            title_bar_left_icon = "appbar.menu",
            multilines_show_more_text = true,
            items_max_lines = 2,
            single_line = false,
            multilines_forced = true,
            items_font_size = 18,
            items_mandatory_font_size = 14,
            onLeftButtonTap = function()
                self_ref:showDocumentMenuOptions(ui, chat_history_manager, config)
            end,
            -- Override onMenuSelect to prevent close_callback from firing on item tap.
            onMenuSelect = function(_self_menu, item)
                if item and item.callback then item.callback() end
                return true
            end,
            onMenuHold = function(_self_menu, item)
                if item and item.hold_callback then item.hold_callback() end
                return true
            end,
        }
        -- close_callback: only fires from onCloseAllMenus (back/X button),
        -- NOT from item tap (we override onMenuSelect above).
        document_menu.close_callback = function()
            if self_ref.current_menu == document_menu then
                self_ref.current_menu = nil
            end
        end

        self.current_menu = document_menu
        logger.info("KOAssistant: Set current_menu to document_menu " .. tostring(document_menu))
        UIManager:show(document_menu)

        -- Restore page from navigation context (e.g., returning from chat list)
        if nav_context.documents_page and nav_context.documents_page > 1 then
            document_menu:onGotoPage(nav_context.documents_page)
        end
    end

    return Documents
end
