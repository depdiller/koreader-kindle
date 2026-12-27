local Device = require("device")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Screen = Device.screen
local _ = require("koassistant_gettext")

local safeClose = require("koassistant.storage.browser.close")

local Domains = {}

-- Show chats grouped by domain
function Domains:showChatsByDomainBrowser(ui, chat_history_manager, config)
    -- Close any existing menu first
    safeClose(self.current_menu)
    self.current_menu = nil

    -- Get chats grouped by domain
    local chats_by_domain = chat_history_manager:getChatsByDomain()

    -- Load domain definitions for display names
    local DomainLoader = require("domain_loader")
    local all_domains = DomainLoader.load()

    -- Build menu items for each domain that has chats
    local menu_items = {}
    local self_ref = self

    -- Get sorted list of domain keys (with chats)
    local domain_keys = {}
    for domain_key, chats in pairs(chats_by_domain) do
        if #chats > 0 then
            table.insert(domain_keys, domain_key)
        end
    end

    -- Sort: domains first (alphabetically by name), then "untagged" at the end
    table.sort(domain_keys, function(a, b)
        if a == "untagged" then return false end
        if b == "untagged" then return true end
        local name_a = all_domains[a] and all_domains[a].name or a
        local name_b = all_domains[b] and all_domains[b].name or b
        return name_a < name_b
    end)

    if #domain_keys == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No saved chats found"),
            timeout = 2,
        })
        return
    end

    for i, domain_key in ipairs(domain_keys) do
        local chats = chats_by_domain[domain_key]
        local chat_count = #chats

        -- Get display name
        local display_name
        if domain_key == "untagged" then
            display_name = _("Untagged")
        elseif all_domains[domain_key] then
            display_name = all_domains[domain_key].name
        else
            display_name = domain_key
        end

        -- Get most recent chat date for this domain
        local most_recent = chats[1] and chats[1].chat and chats[1].chat.timestamp or 0
        local date_str = most_recent > 0 and os.date("%Y-%m-%d", most_recent) or ""

        local right_text = tostring(chat_count) .. " " .. (chat_count == 1 and _("chat") or _("chats")) .. " • " .. date_str

        table.insert(menu_items, {
            text = display_name,
            mandatory = right_text,
            mandatory_dim = true,
            callback = function()
                -- Target function handles closing current_menu
                self_ref:showChatsForDomain(ui, domain_key, chats, all_domains, chat_history_manager, config)
            end
        })
    end

    local Menu = require("ui/widget/menu")
    local domain_menu = Menu:new{
        title = _("Chat History by Domain"),
        title_bar_left_icon = "appbar.menu",
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onLeftButtonTap = function()
            self_ref:showDomainBrowserMenuOptions(ui, chat_history_manager, config)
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
    domain_menu.close_callback = function()
        if self_ref.current_menu == domain_menu then
            self_ref.current_menu = nil
        end
    end

    self.current_menu = domain_menu
    UIManager:show(domain_menu)
end

return Domains
