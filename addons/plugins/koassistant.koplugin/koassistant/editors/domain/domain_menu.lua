local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Menu = require("ui/widget/menu")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local DomainLoader = require("domain_loader")

local DomainMenu = {}

function DomainMenu:showDomainMenu()
    local menu_items = {}
    local custom_domains = self:getCustomDomains()

    -- Add help text at the top
    table.insert(menu_items, {
        text = _("Hold for details • Domains are selected when starting a chat"),
        dim = true,
        enabled = false,
    })

    -- Add "Create New" button
    table.insert(menu_items, {
        text = _("+ Create New Domain"),
        callback = function()
            self:showDomainEditor(nil)
        end,
    })

    -- Get all domains sorted
    local all_domains = DomainLoader.getSortedDomains(custom_domains)

    if #all_domains == 0 then
        table.insert(menu_items, {
            text = _("No domains available"),
            dim = true,
            enabled = false,
        })
        table.insert(menu_items, {
            text = _("Create custom domains here or add .md/.txt files to the domains/ folder"),
            dim = true,
            enabled = false,
        })
    else
        -- Group by source: builtin first, then folder, then UI
        local current_source = nil

        for _idx, domain in ipairs(all_domains) do
            -- Add section header when source changes
            if domain.source ~= current_source then
                current_source = domain.source
                local header_text
                if current_source == "builtin" then
                    header_text = _("BUILT-IN")
                elseif current_source == "folder" then
                    header_text = _("FROM DOMAINS/ FOLDER")
                elseif current_source == "ui" then
                    header_text = _("CUSTOM (UI-CREATED)")
                end
                if header_text then
                    table.insert(menu_items, {
                        text = "▶ " .. header_text,
                        enabled = false,
                        dim = false,
                        bold = true,
                    })
                end
            end

            -- Build item text with preview
            local preview = domain.context:sub(1, 50):gsub("\n", " ")
            if #domain.context > 50 then
                preview = preview .. "..."
            end

            local item_text = domain.display_name

            table.insert(menu_items, {
                text = item_text,
                domain = domain,
                -- No tap callback - domains are selected per-chat
                callback = function()
                    -- Show hint about how domains work
                    UIManager:show(InfoMessage:new{
                        text = _("Domains are selected when starting a chat.\n\nHold to view details or edit."),
                        timeout = 2,
                    })
                end,
                hold_callback = function()
                    self:showDomainDetails(domain)
                end,
            })
        end
    end

    local self_ref = self
    self.domain_menu = Menu:new{
        title = _("Manage Domains"),
        title_bar_left_icon = "appbar.menu",
        onLeftButtonTap = function()
            self_ref:_showMenuOptions()
        end,
        item_table = menu_items,
        width = self.width,
        height = self.height,
        is_borderless = true,
        is_popout = false,
        onMenuSelect = function(_, item)
            if item and item.callback then
                item.callback()
            end
        end,
        onMenuHold = function(_, item)
            if item and item.hold_callback then
                item.hold_callback()
            end
        end,
        close_callback = function()
            UIManager:close(self.domain_menu)
        end,
    }

    UIManager:show(self.domain_menu)
end

function DomainMenu:_showMenuOptions()
    local self_ref = self
    if self._anchored_menu then UIManager:close(self._anchored_menu) end
    self._anchored_menu = ButtonDialog:new{
        buttons = {
            {{ text = _("Manage Behaviors"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                local menu_to_close = self_ref.domain_menu
                self_ref.domain_menu = nil
                UIManager:nextTick(function()
                    if menu_to_close then UIManager:close(menu_to_close) end
                    local BehaviorManager = require("koassistant_ui.behavior_manager")
                    local bm = BehaviorManager:new(self_ref.plugin)
                    bm:show()
                end)
            end }},
            {{ text = _("About Domains"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                UIManager:show(InfoMessage:new{
                    text = _("Domains provide specialized knowledge context to the AI.\n\nUnlike behaviors (which set communication style), domains give the AI expertise in specific subject areas.\n\nDomains are selected per-chat, not globally, making them like 'projects' you can switch between."),
                })
            end }},
            {{ text = _("Delete all custom"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                local custom = self_ref:getCustomDomains()
                if #custom == 0 then
                    UIManager:show(InfoMessage:new{
                        text = _("No custom domains to delete"),
                        timeout = 1,
                    })
                    return
                end
                UIManager:show(ConfirmBox:new{
                    text = T(_("Delete all %1 custom domains?"), #custom),
                    ok_callback = function()
                        self_ref:saveCustomDomains({})
                        self_ref:refreshMenu()
                    end,
                })
            end }},
            {{ text = _("Restore defaults"), align = "left", callback = function()
                UIManager:close(self_ref._anchored_menu)
                UIManager:show(ConfirmBox:new{
                    text = _("This will delete all custom domains and restore built-in defaults. Continue?"),
                    ok_callback = function()
                        self_ref:saveCustomDomains({})
                        self_ref:refreshMenu()
                    end,
                })
            end }},
        },
        shrink_unneeded_width = true,
    }
    ActionMenu.showTitleMenu(self.domain_menu, self._anchored_menu, self, "_anchored_menu")
end

function DomainMenu:refreshMenu()
    if self.domain_menu then
        local current_page = self.domain_menu.page
        UIManager:close(self.domain_menu)
        UIManager:nextTick(function()
            self:show()
            if self.domain_menu and current_page and current_page > 1 then
                self.domain_menu:onGotoPage(current_page)
            end
        end)
    end
end

return DomainMenu
