local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")

-- Each popup owns its own handle. Dismiss before invoking any follow-up action.
return function()
  local dialog
  local buttons = {}

  local function add(label, callback)
    table.insert(buttons, {{
      text = label,
      callback = function()
        UIManager:close(dialog)
        if callback then callback() end
      end,
    }})
  end

  local function show(title)
    dialog = ButtonDialog:new{ title = title, buttons = buttons }
    UIManager:show(dialog)
  end

  return add, show
end
