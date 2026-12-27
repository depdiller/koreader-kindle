local ActionGrid = require("koassistant_ui.action_grid")
local ButtonDialog = require("ui/widget/buttondialog")
local Screen = require("device").screen
local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")

local function showChoiceDialog(title, buttons, max_width)
    local dialog
    for _, button in ipairs(buttons) do
        local choose = button.callback
        button.callback = function()
            UIManager:close(dialog)
            choose()
        end
    end
    local rows, width = ActionGrid.layout(buttons, max_width)
    rows[#rows + 1] = {{
        text = _("Cancel"),
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function() UIManager:close(dialog) end,
    }}
    dialog = ButtonDialog:new{
        title = title,
        title_align = "center",
        width = math.min(max_width, math.max(width, Screen:scaleBySize(230))),
        buttons = rows,
    }
    UIManager:show(dialog)
    return dialog
end

-- Show the content picker for the "Ask every time" mode.
local function showContentPicker(viewer, trigger, title, is_translate, callback, parent)
    local options = {
        { value = "full", label = _("Chat + Info") },
        { value = "qa", label = _("Q & A") },
        { value = "response", label = is_translate and _("Translation only") or _("Reply only") },
        { value = "everything", label = _("All (debug)") },
    }
    local buttons = {}
    for _, opt in ipairs(options) do
        buttons[#buttons + 1] = {
            text = opt.label,
            callback = function() callback(opt.value) end,
        }
    end
    viewer:showShortMenu(trigger, title, buttons, false, parent)
end

return { choice = showChoiceDialog, content = showContentPicker }
