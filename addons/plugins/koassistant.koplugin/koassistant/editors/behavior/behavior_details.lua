local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local ConfirmBox = require("ui/widget/confirmbox")
local TextViewer = require("ui/widget/textviewer")

local BehaviorDetails = {}

function BehaviorDetails:showBehaviorDetails(behavior)
    local source_text
    if behavior.source == "builtin" then
        source_text = _("Built-in")
    elseif behavior.source == "folder" then
        source_text = _("File (behaviors/ folder)")
    elseif behavior.source == "ui" then
        source_text = _("Custom (UI-created)")
    else
        source_text = behavior.source or _("Unknown")
    end

    -- Calculate approximate token count (rough estimate: 4 chars per token)
    local token_estimate = math.ceil(#behavior.text / 4)

    -- Build info text
    local info_parts = {
        behavior.display_name,
        "",
        _("Source") .. ": " .. source_text,
    }

    -- Add metadata if available (from file-based behaviors)
    local metadata = behavior.metadata
    if metadata then
        if metadata.source then
            table.insert(info_parts, _("Based on") .. ": " .. metadata.source)
        end
        if metadata.date then
            table.insert(info_parts, _("Date") .. ": " .. metadata.date)
        end
        if metadata.notes then
            table.insert(info_parts, _("Notes") .. ": " .. metadata.notes)
        end
    end

    table.insert(info_parts, _("Size") .. ": ~" .. token_estimate .. " tokens")
    table.insert(info_parts, "")
    table.insert(info_parts, _("Content") .. ":")
    table.insert(info_parts, behavior.text)

    local info_text = table.concat(info_parts, "\n")

    local buttons = {}

    if behavior.source == "ui" then
        -- UI-created: Edit, Delete, Duplicate
        table.insert(buttons, {
            {
                text = _("Edit"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showBehaviorEditor(behavior)
                end,
            },
            {
                text = _("Delete"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    UIManager:show(ConfirmBox:new{
                        text = T(_("Delete '%1'?"), behavior.name),
                        ok_callback = function()
                            self:deleteCustomBehavior(behavior.id)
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
                    local new_id = self:addCustomBehavior(
                        behavior.name .. " (copy)",
                        behavior.text
                    )
                    self:refreshMenu()
                    UIManager:show(InfoMessage:new{
                        text = _("Behavior duplicated"),
                        timeout = 1,
                    })
                end,
            },
        })
    elseif behavior.source == "folder" then
        -- Folder: View only, show file path info
        table.insert(buttons, {
            {
                text = _("About File-Based Behaviors"),
                callback = function()
                    local BehaviorLoader = require("behavior_loader")
                    UIManager:show(InfoMessage:new{
                        text = string.format(
                            _("This behavior is loaded from a file in:\n\n%s\n\nTo edit, modify the file directly."),
                            BehaviorLoader.getFolderPath()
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
                    self:showBehaviorEditor(nil, behavior.text, behavior.name .. " (copy)")
                end,
            },
        })
    elseif behavior.source == "builtin" then
        -- Built-in: View only, can use as template
        table.insert(buttons, {
            {
                text = _("Use as Template"),
                callback = function()
                    UIManager:close(self.details_dialog)
                    self:showBehaviorEditor(nil, behavior.text, behavior.name .. " (custom)")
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
        title = _("Behavior Details"),
        text = info_text,
        width = self.width,
        height = self.height,
        buttons_table = buttons,
    }

    UIManager:show(self.details_dialog)
end

return BehaviorDetails
