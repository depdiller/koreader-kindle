local UIManager = require("ui/uimanager")

-- Helper to safely close a widget
return function(widget)
    if widget then
        UIManager:close(widget)
    end
end
