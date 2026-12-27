local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Notification = require("ui/widget/notification")
local PinnedManager = require("koassistant_pinned_manager")
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local PinList = require("koassistant.notes.pin_list")

local PinOptions = {}

local function rename(self_ref, entry, context_path, opts)
    local InputDialog = require("ui/widget/inputdialog")
    local input_dialog
    input_dialog = InputDialog:new{
        title = _("Rename Artifact"),
        input = entry.name or entry.action_text or "",
        input_hint = _("Enter a new name"),
        buttons = {
            {
                {
                    text = _("Cancel"),
                    id = "close",
                    callback = function()
                        UIManager:close(input_dialog)
                    end,
                },
                {
                    text = _("Save"),
                    is_enter_default = true,
                    callback = function()
                        local new_name = input_dialog:getInputText()
                        if not new_name or new_name == "" then return end
                        if #new_name > 80 then new_name = new_name:sub(1, 80) end
                        UIManager:close(input_dialog)
                        entry.name = new_name
                        PinnedManager.updatePin(context_path, entry.id, { name = new_name })
                        PinList.refresh(self_ref, context_path, opts)
                    end,
                },
            },
        },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
end

local function confirmDelete(self_ref, entry, context_path, opts)
    UIManager:show(ConfirmBox:new{
        text = _("Delete this pinned artifact?\n\nThis cannot be undone."),
        ok_text = _("Delete"),
        ok_callback = function()
            PinnedManager.removePin(context_path, entry.id)
            UIManager:show(Notification:new{
                text = _("Pinned artifact removed"),
                timeout = 2,
            })
            PinList.refresh(self_ref, context_path, opts)
        end,
    })
end

--- Show options for a pinned artifact (hold menu)
--- @param entry table Pinned entry
--- @param context_path string Document path or special key
--- @param opts table|nil Config for refresh
function PinOptions:showPinnedOptions(entry, context_path, opts)
    local self_ref = self
    local dialog
    dialog = ButtonDialog:new{
        title = entry.name or entry.action_text or _("Pinned"),
        buttons = {
            {
                {
                    text = _("View"),
                    callback = function()
                        UIManager:close(dialog)
                        self_ref:showPinnedViewer(entry, context_path, opts)
                    end,
                },
            },
            {
                {
                    text = _("Rename"),
                    callback = function()
                        UIManager:close(dialog)
                        rename(self_ref, entry, context_path, opts)
                    end,
                },
            },
            {
                {
                    text = _("Delete"),
                    callback = function()
                        UIManager:close(dialog)
                        confirmDelete(self_ref, entry, context_path, opts)
                    end,
                },
            },
            {
                {
                    text = _("Cancel"),
                    callback = function()
                        UIManager:close(dialog)
                    end,
                },
            },
        },
    }
    UIManager:show(dialog)
end

return PinOptions
