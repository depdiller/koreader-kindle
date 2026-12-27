local NetworkMgr = require("ui/network/manager")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local Dialogs = require("koassistant_dialogs")

return function(AskGPT, configuration)
  --- Execute a configurable action gesture (routes to context-specific handler)
  --- @param context string: The action context ("book", "general", or "book+general")
  --- @param action_id string: The action ID
  function AskGPT:executeConfigurableAction(context, action_id)
    -- For compound contexts like "book+general", check if we have a book open
    -- and route to book context if so, otherwise general
    if context == "book+general" then
      if self.ui and self.ui.document then
        self:executeBookLevelAction(action_id)
      else
        self:executeGeneralAction(action_id)
      end
    elseif context == "book" then
      self:executeBookLevelAction(action_id)
    elseif context == "general" then
      self:executeGeneralAction(action_id)
    else
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = T(_("Unknown action context: %1"), context)
      })
    end
  end

  --- Execute a general context action (no book required)
  --- @param action_id string: The action ID
  function AskGPT:executeGeneralAction(action_id)
    -- Get the action from ActionService instance
    local action = self.action_service:getAction("general", action_id)
    if not action then
      -- Also try book+general compound context
      action = self.action_service:getAction("book+general", action_id)
    end
    if not action then
      UIManager:show(InfoMessage:new{
        icon = "notice-warning",
        text = T(_("Action '%1' not found"), action_id)
      })
      return
    end

    -- Make sure we're using the latest configuration
    self:updateConfigFromSettings()

    -- Build config for general context
    -- IMPORTANT: Create a proper shallow copy with a NEW features object
    local config_copy = {}
    for k, v in pairs(configuration or {}) do
      config_copy[k] = v
    end
    -- Create NEW features table (don't share reference with global configuration)
    config_copy.features = {}
    for k, v in pairs((configuration or {}).features or {}) do
      config_copy.features[k] = v
    end
    -- Clear book metadata for general context
    config_copy.features.is_general_context = true
    config_copy.features.book_metadata = nil
    config_copy.features.books_info = nil

    -- Execute the action
    NetworkMgr:runWhenOnline(function()
      Dialogs.executeDirectAction(
        self.ui,
        action,
        nil,  -- No highlighted text for general actions
        config_copy,
        self
      )
    end)
  end
end
