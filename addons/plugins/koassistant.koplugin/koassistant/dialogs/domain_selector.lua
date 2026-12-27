local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local persistDomainSelection = require("koassistant.dialogs.prompts").persist

return function(session, configuration, plugin)
    -- Function to show domain selector
    local function showDomainSelector()
        -- Close the on-screen keyboard first to prevent z-order issues
        session.dialog:onCloseKeyboard()

        local DomainLoader = require("domain_loader")
        -- Get custom domains from settings
        local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local custom_domains = features.custom_domains or {}
        -- Get all domains (folder + UI-created) sorted
        local sorted_domains = DomainLoader.getSortedDomains(custom_domains)

        local selector
        local buttons = {}

        -- "None" option
        local none_prefix = (not session.domain) and "● " or "○ "
        table.insert(buttons, {
            {
                text = none_prefix .. _("None"),
                callback = function()
                    session.domain = nil
                    configuration.features = configuration.features or {}
                    configuration.features.selected_domain = nil
                    persistDomainSelection(plugin, nil)
                    UIManager:close(selector)
                    session.refresh()
                end,
            },
        })

        -- Domain options with source indicators
        for _idx, domain in ipairs(sorted_domains) do
            local prefix = (session.domain == domain.id) and "● " or "○ "
            -- Use display_name which includes source indicator for UI-created domains
            local display_text = prefix .. domain.display_name
            table.insert(buttons, {
                {
                    text = display_text,
                    callback = function()
                        session.domain = domain.id
                        configuration.features = configuration.features or {}
                        configuration.features.selected_domain = domain.id
                        persistDomainSelection(plugin, domain.id)
                        UIManager:close(selector)
                        session.refresh()
                    end,
                },
            })
        end

        -- Close button
        table.insert(buttons, {
            {
                text = _("Close"),
                id = "close",
                callback = function()
                    UIManager:close(selector)
                end,
            },
        })

        local ButtonDialog = require("ui/widget/buttondialog")
        selector = ButtonDialog:new{
            title = _("Select Domain"),
            buttons = buttons,
        }
        UIManager:show(selector)
    end

    -- Get domain display name for button
    local function getDomainDisplayName()
        if not session.domain then
            return _("None")
        end
        local DomainLoader = require("domain_loader")
        -- Get custom domains from settings for lookup
        local features = plugin and plugin.settings and plugin.settings:readSetting("features") or {}
        local custom_domains = features.custom_domains or {}
        local domain = DomainLoader.getDomainById(session.domain, custom_domains)
        if domain then
            return domain.display_name
        end
        return session.domain
    end
    return showDomainSelector, getDomainDisplayName
end
