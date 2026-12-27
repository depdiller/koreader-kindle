local UIManager = require("ui/uimanager")
local logger = require("logger")

return function(AskGPT)
  function AskGPT:_cancelXrayReopen()
    local callback = self._xray_reopen
    if not callback then return end
    self._xray_reopen = nil
    UIManager:unschedule(callback)
  end

  function AskGPT:onCloseDocument()
    self:_cancelXrayReopen()
    if self._file_dialog_registration then
      UIManager:unschedule(self._file_dialog_registration)
      self._file_dialog_registration = nil
    end
    local browser = package.loaded.koassistant_xray_browser
    if browser then
      browser:releaseReader(self)
    end
  end

  function AskGPT:registerToMainMenu()
    -- Add to KOReader's main menu
    if not self.menu_item and self.ui and self.ui.menu then
      self.menu_item = self.ui.menu:registerToMainMenu(self)
      logger.info("Registered KOAssistant to main menu")
    else
      if not self.ui then
        logger.warn("Cannot register to main menu: UI not available")
      elseif not self.ui.menu then
        logger.warn("Cannot register to main menu: Menu not available")
      end
    end
  end
end
