local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local logger = require("logger")

return function(AskGPT)
  --- Open KOAssistant settings via menu traversal
  --- Opens the main menu at the Tools tab and selects KOAssistant
  function AskGPT:onKOAssistantSettings()
    logger.info("KOAssistant: Opening settings via menu traversal")

    -- Determine Tools tab index (3 in FileManager, 4 in Reader)
    local tools_tab_index = self.ui.document and 4 or 3

    -- Show main menu at Tools tab, then traverse to KOAssistant
    if self.ui.menu and self.ui.menu.onShowMenu then
      self.ui.menu:onShowMenu(tools_tab_index)

      -- Schedule menu item selection after menu is shown
      UIManager:scheduleIn(0.2, function()
        local menu_container = self.ui.menu.menu_container
        if menu_container and menu_container[1] then
          local touch_menu = menu_container[1]
          local menu_items = touch_menu.item_table
          if menu_items then
            for i = 1, #menu_items do
              local item = menu_items[i]
              if item.text == _("KOAssistant") then
                touch_menu:onMenuSelect(item)
                return
              end
            end
          end
        end
      end)
    end

    return true
  end
end
