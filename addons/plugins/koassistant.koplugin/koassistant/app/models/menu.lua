local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local ModelLists = require("koassistant_model_lists")

return function(AskGPT)
  local createHoldCallback = require("koassistant.app.models.hold")
  local addManagementOptions = require("koassistant.app.models.management")

  local function buildDisplayName(model, is_custom, system_default, user_default)
    local display_name = model
    if is_custom then
      display_name = "★ " .. display_name
    end

    -- Add default indicators
    local is_system_default = (model == system_default)
    local is_user_default = (model == user_default)

    if is_user_default and user_default == system_default then
      -- User explicitly set system default as their default - just show "(default)"
      display_name = display_name .. " " .. _("(default)")
    elseif is_user_default then
      -- User has a custom default different from system default
      display_name = display_name .. " " .. _("(your default)")
    elseif is_system_default and not user_default then
      -- No user default set, show system default
      display_name = display_name .. " " .. _("(default)")
    elseif is_system_default and user_default then
      -- User has a different default, mark system default
      display_name = display_name .. " " .. _("(system default)")
    end

    return display_name
  end

  local function modelChoices(models, custom_models)
    -- Build unified list of all models (built-in first, then custom)
    local all_models = {}

    -- Add built-in models (preserves order from model lists file)
    for i = 1, #models do
      table.insert(all_models, {
        name = models[i],
        is_custom = false,
      })
    end

    -- Add custom models at the end
    for _idx, model in ipairs(custom_models) do
      table.insert(all_models, {
        name = model,
        is_custom = true,
      })
    end
    return all_models
  end

  -- Helper: Build model selection sub-menu for current provider
  -- @param simplified: if true, shows only model list without management options (for quick settings)
  function AskGPT:buildModelMenu(simplified)
    local self_ref = self
    local provider = self:getCurrentProvider()
    local is_custom_provider = self:isCustomProvider(provider)
    local custom_provider_config = is_custom_provider and self:getCustomProvider(provider) or nil

    -- Get models: built-in providers have model lists, custom providers only have custom models
    local models = {}
    if not is_custom_provider then
      models = ModelLists[provider] or {}
    end

    -- Get defaults
    local Defaults = require("koassistant_api.defaults")
    local provider_defaults = Defaults.ProviderDefaults[provider]
    local system_default = nil
    if is_custom_provider and custom_provider_config then
      system_default = custom_provider_config.default_model
    elseif provider_defaults then
      system_default = provider_defaults.model
    end

    local user_default = self:getUserDefaultModel(provider)
    local effective_default = user_default or system_default or ""
    local custom_models = self:getCustomModels(provider)
    local items = {}

    -- Get display name for provider (used in messages)
    local provider_display_name
    if is_custom_provider and custom_provider_config then
      provider_display_name = custom_provider_config.name
    else
      provider_display_name = provider:gsub("^%l", string.upper)
    end

    -- Add helper text at the top (only in full mode)
    if not simplified then
      table.insert(items, {
        text = _("Hold to manage. ★ = custom"),
        enabled = false,
      })
    end

    local all_models = modelChoices(models, custom_models)
    -- Create menu items from model list
    for _idx, model_info in ipairs(all_models) do
      local model_copy = model_info.name  -- Capture for closure
      local is_custom = model_info.is_custom

      table.insert(items, {
        text = buildDisplayName(model_copy, is_custom, system_default, user_default),
        checked_func = function()
          local f = self_ref.settings:readSetting("features") or {}
          local selected = f.model or effective_default
          return selected == model_copy
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          f.model = model_copy
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          self_ref:updateConfigFromSettings()
          UIManager:show(Notification:new{
            text = T(_("Model: %1"), model_copy),
            timeout = 1.5,
          })
        end,
        hold_callback = createHoldCallback(self_ref, provider, provider_display_name, model_copy, is_custom),
        keep_menu_open = true,
      })
    end

    -- Add management options (only in full mode)
    if not simplified then
      addManagementOptions(items, self_ref, provider, custom_models)
    end

    if #items == 0 then  -- No models at all (simplified mode with no models)
      -- No predefined models, add a note
      table.insert(items, 1, {
        text = _("No predefined models"),
        enabled = false,
      })
    end

    return items
  end
end
