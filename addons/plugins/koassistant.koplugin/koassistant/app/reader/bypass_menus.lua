local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local ActionService = require("action_service")

return function(AskGPT)
  -- Build menu for selecting highlight bypass action
  function AskGPT:buildHighlightBypassActionMenu()
    local self_ref = self
    local menu_items = {}
    local features = self.settings:readSetting("features") or {}

    -- Get all highlight-context actions using action_service (handles built-in + custom)
    local all_actions = self.action_service:getAllHighlightActionsWithMenuState()

    -- Also add special actions (translate, dictionary) if not already included
    local Actions = require("prompts/actions")
    local action_ids = {}
    for _i, item in ipairs(all_actions) do
      action_ids[item.action.id] = true
    end

    if Actions.special then
      if Actions.special.translate and not action_ids["translate"] then
        table.insert(all_actions, { action = Actions.special.translate })
      end
      if Actions.special.dictionary and not action_ids["dictionary"] then
        table.insert(all_actions, { action = Actions.special.dictionary })
      end
    end

    for _i, item in ipairs(all_actions) do
      local action = item.action
      local action_id = action.id
      local action_text = ActionService.getActionDisplayText(action, features)
      table.insert(menu_items, {
        text = action_text,
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          local current = f.highlight_bypass_action or "translate"
          return current == action_id
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.highlight_bypass_action = action_id
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          UIManager:show(Notification:new{
            text = T(_("Bypass action: %1"), action_text),
            timeout = 1.5,
          })
        end,
      })
    end

    return menu_items
  end

  -- Build menu for selecting dictionary bypass action
  function AskGPT:buildDictionaryBypassActionMenu()
    local self_ref = self
    local menu_items = {}
    local features = self.settings:readSetting("features") or {}

    -- Get all highlight-context actions using action_service (handles built-in + custom)
    local all_actions = self.action_service:getAllHighlightActionsWithMenuState()

    -- Also add special actions (translate, dictionary) if not already included
    local Actions = require("prompts/actions")
    local action_ids = {}
    for _i, item in ipairs(all_actions) do
      action_ids[item.action.id] = true
    end

    if Actions.special then
      -- Dictionary should be first for this menu
      if Actions.special.dictionary and not action_ids["dictionary"] then
        table.insert(all_actions, 1, { action = Actions.special.dictionary })
      end
      if Actions.special.translate and not action_ids["translate"] then
        table.insert(all_actions, { action = Actions.special.translate })
      end
    end

    for _i, item in ipairs(all_actions) do
      local action = item.action
      local action_id = action.id
      local action_text = ActionService.getActionDisplayText(action, features)
      table.insert(menu_items, {
        text = action_text,
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          local current = f.dictionary_bypass_action or "dictionary"
          return current == action_id
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.dictionary_bypass_action = action_id
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          UIManager:show(Notification:new{
            text = T(_("Bypass action: %1"), action_text),
            timeout = 1.5,
          })
        end,
      })
    end

    return menu_items
  end
end
