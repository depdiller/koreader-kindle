local ActionMenu = require("koassistant_ui.action_menu")
local ButtonDialog = require("ui/widget/buttondialog")
local _ = require("koassistant_gettext")

local safeClose = require("koassistant.storage.browser.close")

local Navigation = {}


function Navigation:showChatListMenuOptions(ui, document, chat_history_manager, config, nav_context)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog
    local buttons = {
        {{ text = _("Delete all chats for this book"), align = "left", callback = function()
            safeClose(dialog)
            self_ref.current_options_dialog = nil
            self_ref:confirmBulkDelete(ui, chat_history_manager, config, document, nav_context)
        end }},
    }

    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    self.current_options_dialog = dialog
    ActionMenu.showTitleMenu(self.current_menu, dialog, self, "current_options_dialog")
end

function Navigation:showDocumentMenuOptions(ui, chat_history_manager, config)
    -- Close any existing options dialog first
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    local buttons = {
        {{ text = _("Notebooks"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showNotebookBrowser() end
        end }},
        {{ text = _("Artifacts"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showArtifactBrowser() end
        end }},
        {{ text = _("View by Domain"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
        end }},
        {{ text = _("View by Tag"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
        end }},
        {{ text = _("Delete all chats"), align = "left", callback = function()
            safeClose(dialog)
            self_ref.current_options_dialog = nil
            self_ref:confirmBulkDelete(ui, chat_history_manager, config)
        end }},
    }

    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    self.current_options_dialog = dialog
    ActionMenu.showTitleMenu(self.current_menu, dialog, self, "current_options_dialog")
end

local function browse(self, ui, chat_history_manager, config, by_tag)
    safeClose(self.current_options_dialog)

    local self_ref = self
    local dialog

    local function navClose()
        safeClose(dialog)
        self_ref.current_options_dialog = nil
        local menu_to_close = self_ref.current_menu
        self_ref.current_menu = nil
        return menu_to_close
    end

    local buttons = {
        {{ text = _("Notebooks"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showNotebookBrowser() end
        end }},
        {{ text = _("Artifacts"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            if ui.koassistant then ui.koassistant:showArtifactBrowser() end
        end }},
        {{ text = by_tag and _("View by Tag") or _("View by Domain"), align = "left", callback = function()
            safeClose(navClose())
            if by_tag then
                self_ref:showChatsByTagBrowser(ui, chat_history_manager, config)
            else
                self_ref:showChatsByDomainBrowser(ui, chat_history_manager, config)
            end
        end }},
        {{ text = _("Chat History"), align = "left", callback = function()
            local mc = navClose()
            safeClose(mc)
            self_ref:showChatHistoryBrowser(ui, nil, chat_history_manager, config)
        end }},
    }

    dialog = ButtonDialog:new{
        buttons = buttons,
        shrink_unneeded_width = true,
    }
    self.current_options_dialog = dialog
    ActionMenu.showTitleMenu(self.current_menu, dialog, self, "current_options_dialog")
end

function Navigation:showDomainBrowserMenuOptions(ui, chat_history_manager, config)
    browse(self, ui, chat_history_manager, config, true)
end

function Navigation:showTagBrowserMenuOptions(ui, chat_history_manager, config)
    browse(self, ui, chat_history_manager, config, false)
end

return Navigation
