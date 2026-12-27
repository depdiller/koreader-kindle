local UIManager = require("ui/uimanager")

local function showNotebookWindow(owner, window)
  if owner then
    owner:showOwnedMenu(window)
  else
    UIManager:show(window)
  end
end

return showNotebookWindow
