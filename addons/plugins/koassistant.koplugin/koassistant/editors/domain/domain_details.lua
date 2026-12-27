local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")
local DomainLoader = require("domain_loader")

local DomainDetails = {}

function DomainDetails:showDomainDetails(domain)
    local source_text
    if domain.source == "builtin" then
        source_text = _("Built-in")
    elseif domain.source == "folder" then
        source_text = _("File (domains/ folder)")
    elseif domain.source == "ui" then
        source_text = _("Custom (UI-created)")
    else
        source_text = domain.source or _("Unknown")
    end

    -- Calculate approximate token count
    local token_estimate = math.ceil(#domain.context / 4)

    -- Build info text
    local info_parts = {
        domain.display_name,
        "",
        _("Source") .. ": " .. source_text,
    }

    -- Add metadata if available (from file-based domains)
    local metadata = domain.metadata
    if metadata then
        if metadata.notes then
            table.insert(info_parts, _("Notes") .. ": " .. metadata.notes)
        end
    end

    table.insert(info_parts, _("Size") .. ": ~" .. token_estimate .. " tokens")
    table.insert(info_parts, "")
    table.insert(info_parts, _("Content") .. ":")
    table.insert(info_parts, domain.context)

    local info_text = table.concat(info_parts, "\n")

    local buttons = {}

    if domain.source == "ui" then
        -- UI-created: Edit, Delete, Duplicate
        table.insert(buttons, {
            {
                text = _("Edit"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(domain)
                end,
            },
            {
                text = _("Delete"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Delete '%1'?"), domain.name),
                        ok_callback = function()
                            self:deleteCustomDomain(domain.id)
                            self:refreshMenu()
                        end,
                    })
                end,
            },
        })
        table.insert(buttons, {
            {
                text = _("Duplicate"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:addCustomDomain(
                        domain.name .. " (copy)",
                        domain.context
                    )
                    self:refreshMenu()
                    UIManager:show(InfoMessage:new{
                        text = _("Domain duplicated"),
                        timeout = 1,
                    })
                end,
            },
        })
    elseif domain.source == "folder" then
        -- Folder: View only, show file path info
        table.insert(buttons, {
            {
                text = _("About File-Based Domains"),
                callback = function()
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            _("This domain is loaded from a file in:\n\n%s\n\nTo edit, modify the file directly."),
                            DomainLoader.getFolderPath()
                        ),
                    })
                end,
            },
        })
        table.insert(buttons, {
            {
                text = _("Use as Template"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(nil, domain.context, domain.name .. " (copy)")
                end,
            },
        })
    elseif domain.source == "builtin" then
        -- Built-in: View only, can use as template
        table.insert(buttons, {
            {
                text = _("Use as Template"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showDomainEditor(nil, domain.context, domain.name .. " (custom)")
                end,
            },
        })
    end

    -- Add Close button
    table.insert(buttons, {
        {
            text = _("Close"),
            callback = function()
                UIManager:close(self.details_dialog)
            end,
        },
    })

    self.details_dialog = TextViewer:new{
        title = _("Domain Details"),
        text = info_text,
        width = self.width,
        height = self.height,
        buttons_table = buttons,
    }

    UIManager:show(self.details_dialog)
end

return DomainDetails
