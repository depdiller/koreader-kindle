local UIManager = require("ui/uimanager")

-- Reopen with a fresh snapshot after every toggle. Old callbacks still own the
-- values they displayed, including false and nil from legacy backup manifests.
return function(selection, reopen, submit)
  local ButtonDialog = require("ui/widget/buttondialog")
  local dialog
  local buttons = {}

  local function snapshot()
    local copy = {}
    for key, value in pairs(selection) do copy[key] = value end
    return copy
  end

  local function toggle(key, text, enabled)
    buttons[#buttons + 1] = {{
      text = text,
      enabled = enabled,
      callback = function()
        UIManager:close(dialog)
        local changed = snapshot()
        changed[key] = not changed[key]
        reopen(changed)
      end,
    }}
  end

  local function show(title, label)
    buttons[#buttons + 1] = {{
      text = label,
      callback = function()
        UIManager:close(dialog)
        submit(snapshot())
      end,
    }}
    dialog = ButtonDialog:new{ title = title, buttons = buttons }
    UIManager:show(dialog)
  end

  return buttons, toggle, show
end
