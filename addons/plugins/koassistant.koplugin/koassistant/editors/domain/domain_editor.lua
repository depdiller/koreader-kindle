local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local DomainLoader = require("domain_loader")
local Dialogs = require("koassistant.editors.profiles.dialogs")

local DomainEditor = {}

-- Show domain editor dialog
-- @param domain: Existing domain to edit (nil for new)
-- @param template_context: Optional context to pre-fill (for "Use as Template")
-- @param template_name: Optional name to pre-fill
function DomainEditor:showDomainEditor(domain, template_context, template_name)
    local is_new = (domain == nil)
    local initial_name = domain and domain.name or template_name or ""
    local initial_context = domain and domain.context or template_context or ""

    Dialogs.name(self, {
        title = is_new and _("New Domain - Name") or _("Edit Domain - Name"),
        input = initial_name,
        input_hint = _("Enter domain name..."),
        description = _("Give this domain a descriptive name (e.g., 'Research', 'Creative Writing', 'Philosophy')."),
        reopen = function(content, name)
            self:showDomainEditor(domain, content, name)
        end,
        next = function(name)
            self:showDomainContextEditor(domain, name, initial_context)
        end,
    })
end

-- Step 2: Full-screen text editor for domain context
function DomainEditor:showDomainContextEditor(domain, name, initial_context)
    local is_new = (domain == nil)
    Dialogs.content(self, {
        name = name,
        is_new = is_new,
        title = is_new and _("New Domain - Context") or _("Edit Domain - Context"),
        input = initial_context,
        input_hint = _("Enter domain knowledge context..."),
        description = T(_("Name: %1\n\nDescribe the knowledge area, terminology, and how the AI should approach topics in this domain."), name),
        empty_message = function()
            return _("Please enter domain context")
        end,
        save = function(context)
            if is_new then
                self:addCustomDomain(name, context)
            else
                self:updateCustomDomain(domain.id, name, context)
            end
        end,
    })
end

-- Show template selector dialog
function DomainEditor:showTemplateSelector(callback)
    local custom_domains = self:getCustomDomains()
    local all_domains = DomainLoader.getSortedDomains(custom_domains)

    local buttons = {}

    -- "Start blank" option
    table.insert(buttons, {
        {
            text = _("Start Blank"),
            callback = function()
                UIManager:close(self.template_dialog)
                callback("", nil)
            end,
        },
    })

    if #all_domains == 0 then
        table.insert(buttons, {
            {
                text = _("(No existing domains to use as template)"),
                enabled = false,
            },
        })
    else
        -- Add all domains as template options
        for _idx, domain in ipairs(all_domains) do
            local source_indicator = ""
            if domain.source == "ui" then
                source_indicator = " (custom)"
            end

            table.insert(buttons, {
                {
                    text = domain.name .. source_indicator,
                    callback = function()
                        UIManager:close(self.template_dialog)
                        callback(domain.context, domain.name)
                    end,
                },
            })
        end
    end

    -- Add cancel button
    table.insert(buttons, {
        {
            text = _("Cancel"),
            callback = function()
                UIManager:close(self.template_dialog)
            end,
        },
    })

    self.template_dialog = ButtonDialog:new{
        title = _("Use as Template"),
        buttons = buttons,
    }

    UIManager:show(self.template_dialog)
end

return DomainEditor
