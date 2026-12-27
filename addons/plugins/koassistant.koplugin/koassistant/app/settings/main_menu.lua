local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local SettingsSchema = require("koassistant_settings_schema")
local SettingsManager = require("koassistant_ui.settings_manager")

return function(AskGPT)
  function AskGPT:addToMainMenu(menu_items)
    menu_items["koassistant"] = {
      text = _("KOAssistant"),
      sorting_hint = "tools",
      sorting_order = 1,
      sub_item_table_func = function()
        self:ensureInitialized()
        return SettingsManager:generateMenuFromSchema(self, SettingsSchema)
      end,
    }
  end


  function AskGPT:showManageModelsDialog()
    -- Show a message that this feature is now managed through model_lists.lua
    UIManager:show(InfoMessage:new{
      text = _("Model lists are now managed through the model_lists.lua file. Please edit this file to add or remove models."),
    })
  end
end
