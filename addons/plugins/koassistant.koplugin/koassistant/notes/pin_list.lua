local InfoMessage = require("ui/widget/infomessage")
local Menu = require("ui/widget/menu")
local PinnedManager = require("koassistant_pinned_manager")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local Constants = require("koassistant_constants")
local _ = require("koassistant_gettext")

local PinList = {}

--- Show list of pinned artifacts for a given context
--- @param entries table Array of pinned entries
--- @param title string Menu title
--- @param context_path string Document path or special key
--- @param opts table|nil Config passed through for refresh
function PinList:showPinnedList(entries, title, context_path, opts)
    if #entries == 0 then
        UIManager:show(InfoMessage:new{
            text = _("No pinned artifacts."),
            timeout = 2,
        })
        return
    end

    local self_ref = self
    local enable_emoji = opts and opts.enable_emoji
    local menu_items = {}

    for _idx, entry in ipairs(entries) do
        local captured = entry
        local date_str = entry.timestamp > 0 and os.date("%Y-%m-%d", entry.timestamp) or ""
        local display_name = captured.name or captured.action_text or _("Chat")
        local display_text = Constants.getEmojiText("\u{1F4CC}", display_name, enable_emoji)
        if captured.book_title then
            display_text = display_text .. " \u{00B7} " .. captured.book_title
        end

        table.insert(menu_items, {
            text = display_text,
            mandatory = (captured.model or "") .. " \u{00B7} " .. date_str,
            mandatory_dim = true,
            callback = function()
                self_ref:showPinnedViewer(captured, context_path, opts)
            end,
            hold_callback = function()
                self_ref:showPinnedOptions(captured, context_path, opts)
            end,
        })
    end

    -- Close existing menu if re-showing
    if self.current_pinned_menu then
        UIManager:close(self.current_pinned_menu)
        self.current_pinned_menu = nil
    end

    local menu = Menu:new{
        title = title,
        item_table = menu_items,
        is_borderless = true,
        is_popout = false,
        width = Screen:getWidth(),
        height = Screen:getHeight(),
        onMenuSelect = function(_self_menu, item)
            if item and item.callback then item.callback() end
            return true
        end,
        onMenuHold = function(_self_menu, item)
            if item and item.hold_callback then item.hold_callback() end
            return true
        end,
        onReturn = function()
            if self_ref.current_pinned_menu then
                UIManager:close(self_ref.current_pinned_menu)
                self_ref.current_pinned_menu = nil
            end
            UIManager:nextTick(function()
                self_ref:showArtifactBrowser(opts)
            end)
        end,
        multilines_show_more_text = true,
        items_max_lines = 2,
        single_line = false,
        multilines_forced = true,
        items_font_size = 18,
        items_mandatory_font_size = 14,
    }

    menu.close_callback = function()
        if self_ref.current_pinned_menu == menu then
            self_ref.current_pinned_menu = nil
        end
    end

    -- Enable return button (back arrow to artifact browser)
    menu.paths = menu.paths or {}
    table.insert(menu.paths, true)
    if menu.page_return_arrow then
        menu.page_return_arrow:show()
        menu.page_return_arrow:enableDisable(true)
    end

    self.current_pinned_menu = menu
    UIManager:show(menu)
end

function PinList.refresh(self, context_path, opts)
    if self.current_pinned_menu then
        UIManager:close(self.current_pinned_menu)
        self.current_pinned_menu = nil
        local entries = PinnedManager.getPinnedForDocument(context_path)
        if #entries > 0 then
            self:showPinnedList(entries, _("Pinned"), context_path, opts)
        end
    end
end

return PinList
