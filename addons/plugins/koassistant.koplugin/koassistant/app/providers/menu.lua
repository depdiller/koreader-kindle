local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local ActionService = require("action_service")

return function(AskGPT)
  -- Helper: Build reading features sub-menu dynamically from actions with in_reading_features flag
  -- Used by settings schema - items are built at runtime from action definitions
  function AskGPT:buildReadingFeaturesMenu()
    local self_ref = self
    local items = {}
    local features = self.settings:readSetting("features") or {}

    -- Get reading features actions from action service
    local reading_actions = self.action_service:getReadingFeaturesActions()

    for _i, action in ipairs(reading_actions) do
      -- Look up full action to get data access flags for indicators
      local full_action = self.action_service:getAction("book", action.id)
      table.insert(items, {
        text = ActionService.getActionDisplayText(full_action or action, features),
        info_text = action.info_text,
        callback = function()
          self_ref:executeBookLevelAction(action.id)
        end,
      })
    end

    return items
  end

  local function createProviderCallback(self_ref, prov_id, display_name)
    return function()
      local features = self_ref.settings:readSetting("features") or {}
      local old_provider = features.provider

      -- Reset model to new provider's effective default when provider changes
      if old_provider ~= prov_id then
        features.model = self_ref:getEffectiveDefaultModel(prov_id)
      end

      features.provider = prov_id
      self_ref.settings:saveSetting("features", features)
      self_ref.settings:flush()
      self_ref:updateConfigFromSettings()
      -- Show toast confirmation
      UIManager:show(Notification:new{
        text = T(_("Provider: %1"), display_name),
        timeout = 1.5,
      })
    end
  end

  local function sortedProviders(builtin_providers, custom_providers)
    -- Build unified list of all providers for sorting
    local all_providers = {}

    -- Add built-in providers
    for _i, provider in ipairs(builtin_providers) do
      table.insert(all_providers, {
        id = provider,
        display_name = provider:gsub("^%l", string.upper),  -- Capitalize
        is_custom = false,
      })
    end

    -- Add custom providers
    for _i, cp in ipairs(custom_providers) do
      table.insert(all_providers, {
        id = cp.id,
        display_name = cp.name,
        is_custom = true,
        config = cp,
      })
    end

    -- Sort alphabetically by display name (case-insensitive)
    table.sort(all_providers, function(a, b)
      return a.display_name:lower() < b.display_name:lower()
    end)
    return all_providers
  end


  -- Helper: Build provider selection sub-menu
  -- @param simplified: if true, shows only provider list without management options (for quick settings)
  function AskGPT:buildProviderMenu(simplified)
    local self_ref = self
    local current = self:getCurrentProvider()
    local ModelLists = require("koassistant_model_lists")
    local builtin_providers = ModelLists.getAllProviders()
    local custom_providers = self:getCustomProviders()
    local items = {}

    local all_providers = sortedProviders(builtin_providers, custom_providers)
    -- Create menu items from sorted list
    for _i, prov in ipairs(all_providers) do
      local prov_copy = prov  -- Capture for closure
      local text = prov.is_custom and ("★ " .. prov.display_name) or prov.display_name
      local item = {
        text = text,
        checked_func = function() return self_ref:getCurrentProvider() == prov_copy.id end,
        radio = true,
        callback = createProviderCallback(self_ref, prov_copy.id, prov_copy.display_name),
        keep_menu_open = true,
      }

      -- Add hold callback for custom providers
      if prov.is_custom then
        item.hold_callback = function()
          self_ref:showCustomProviderOptions(prov_copy.config)
        end
      end

      table.insert(items, item)
    end

    -- Add management options (only in full mode, not quick settings)
    if not simplified then
      if items[#items] then items[#items].separator = true end

      -- Add local provider preset option
      table.insert(items, {
        text = _("Quick setup: Local provider..."),
        callback = function()
          self_ref:showLocalProviderPresets()
        end,
        keep_menu_open = false,
      })

      -- Add custom provider option
      table.insert(items, {
        text = _("Add custom provider..."),
        callback = function()
          self_ref:showAddCustomProviderDialog()
        end,
        keep_menu_open = false,  -- Close menu for dialog
      })

      -- Manage custom providers (only if there are any)
      if #custom_providers > 0 then
        table.insert(items, {
          text = T(_("Manage custom providers (%1)..."), #custom_providers),
          callback = function()
            self_ref:showManageCustomProvidersMenu()
          end,
          keep_menu_open = false,
        })
      end
    end

    return items
  end
end
