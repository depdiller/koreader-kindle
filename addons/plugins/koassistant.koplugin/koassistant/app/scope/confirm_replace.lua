local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

return function(title, replace)
  local dialog
  dialog = ButtonDialog:new{
    title = title,
    buttons = {
      {{
        text = _("Replace"),
        callback = function()
          UIManager:close(dialog)
          replace()
        end,
      }},
      {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(dialog)
        end,
      }},
    },
  }
  UIManager:show(dialog)
end
