local ActionMenu = require("koassistant_ui.action_menu")
local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = Device.screen
local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")

local safeClose = require("koassistant.storage.browser.close")

local Starred = {}

-- Show all starred chats across all contexts
function Starred:showStarredChats(ui, chat_history_manager, config, nav_context)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    local starred = chat_history_manager:getStarredChats()
    if #starred == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No starred chats."),
            timeout = 2,
        })
        return
    end

    local self_ref = self
    local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
    local menu_items = {}

    for _idx, item in ipairs(starred) do
        local chat = item.chat
        local doc_path = item.document_path
        local captured_chat = chat
        local captured_path = doc_path

        local date_str = os.date("%Y-%m-%d %H:%M", chat.timestamp or 0)
        local title = chat.title or "Untitled"
        local short_model = (chat.model or ""):gsub("%-20%d%d%d%d%d%d$", "")

        -- Show book context info
        local context_label = ""
        if doc_path == "__GENERAL_CHATS__" then
            context_label = _("General")
        elseif doc_path == "__MULTI_BOOK_CHATS__" then
            context_label = _("Multi-Book")
        else
            context_label = chat.book_title or doc_path:match("([^/]+)%.[^%.]+$") or ""
        end

        local chat_display = Constants.getEmojiText("\u{2B50}", title, enable_emoji)
        local msg_count = #(chat.messages or {})

        table.insert(menu_items, {
            text = chat_display,
            info = context_label ~= "" and context_label or nil,
            mandatory = date_str .. " \u{00B7} " .. short_model .. " \u{00B7} " .. msg_count,
            mandatory_dim = true,
            callback = function()
                -- Build a minimal document object for showChatOptions
                local document = {
                    path = captured_path,
                    title = context_label,
                }
                self_ref:showChatOptions(ui, captured_path, captured_chat, chat_history_manager, config, document, nav_context or {}, function()
                    self_ref:showStarredChats(ui, chat_history_manager, config, nav_context)
                end)
            end,
        })
    end

    local menu
    menu = Menu:new{
        title = _("Starred Chats"),
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:showStarredMenuOptions(ui, chat_history_manager, config)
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
            safeClose(self_ref.current_menu)
            self_ref.current_menu = nil
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    menu.close_callback = function()
        if self_ref.current_menu == menu then
            self_ref.current_menu = nil
        end
    end

    -- Enable return button (back arrow to chat history)
    menu.paths = menu.paths or {}
    table.insert(menu.paths, true)
    if menu.page_return_arrow then
        menu.page_return_arrow:show()
        menu.page_return_arrow:enableDisable(true)
    end

    self.current_menu = menu
    UIManager:show(menu)
end

-- Navigation menu for starred chats browser
function Starred:showStarredMenuOptions(ui, chat_history_manager, config)
    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    dialog = ButtonDialog:new{
        buttons = {
            {{ text = _("Chat History"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                self_ref:showChatHistoryBrowser(ui, chat_history_manager, config)
            end }},
            {{ text = _("Notebooks"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                local AskGPT = self_ref:getAskGPTInstance()
                if AskGPT then AskGPT:showNotebookBrowser() end
            end }},
            {{ text = _("Artifacts"), align = "left", callback = function()
                local mc = navClose()
                safeClose(mc)
                local AskGPT = self_ref:getAskGPTInstance()
                if AskGPT then AskGPT:showArtifactBrowser() end
            end }},
        },
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(self_ref.current_menu, dialog)
end

return Starred
