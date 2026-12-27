local Device = require("device")
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local Screen = Device.screen
local _ = require("koassistant_gettext")
local Constants = require("koassistant_constants")

local safeClose = require("koassistant.storage.browser.close")

local Tags = {}

-- Show chats grouped by tag
function Tags:showChatsByTagBrowser(ui, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get all tags with chat counts
    local tag_counts = chat_history_manager:getTagChatCounts()

    -- Build menu items for each tag that has chats
    local menu_items = {}
    local self_ref = self

    -- Get sorted list of tags
    local tags = {}
    for tag, count in pairs(tag_counts) do
        if count > 0 then
            table.insert(tags, { name = tag, count = count })
        end
    end

    -- Sort alphabetically by tag name
    table.sort(tags, function(a, b)
        return a.name < b.name
    end)

    if #tags == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No tagged chats found.\n\nYou can add tags to chats from the chat options menu."),
            timeout = 3,
        })
        -- Go back to document view
        self:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        return
    end

    local enable_emoji = config and config.features and config.features.enable_emoji_icons == true
    for i, tag_info in ipairs(tags) do
        local tag = tag_info.name
        local chat_count = tag_info.count

        -- Get most recent chat date for this tag
        local chats = chat_history_manager:getChatsByTag(tag)
        local most_recent = chats[1] and chats[1].chat and chats[1].chat.timestamp or 0
        local date_str = most_recent > 0 and os.date("%Y-%m-%d", most_recent) or ""

        local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

        table.insert(menu_items, {
            text = Constants.getEmojiText("\u{1F3F7}\u{FE0F}", "#" .. tag, enable_emoji),
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Target function handles closing current_menu
                self_ref:showChatsForTag(ui, tag, chat_history_manager, config)
            end
        })
    end

    local tag_menu = Menu:new{
        title = _("Chat History by Tag"),
        title_bar_left_icon = "appbar.menu",
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onLeftButtonTap = function()
            self_ref:showTagBrowserMenuOptions(ui, chat_history_manager, config)
        end,
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        item_table = menu_items,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }
    tag_menu.close_callback = function()
        if self_ref.current_menu == tag_menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = tag_menu
    UIManager:show(tag_menu)
end

return Tags
