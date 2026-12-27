local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local T = require("ffi/util").template
local ModelLists = require("koassistant_model_lists")
local hasFileApiKey = require("koassistant.app.providers.keys").hasFileApiKey
local hasAnyApiKeys = require("koassistant.app.providers.keys").hasAnyApiKeys
local maskApiKey = require("koassistant.app.providers.keys").maskApiKey

return function(AskGPT)
  -- Helper: Build API Keys management menu
  function AskGPT:buildApiKeysMenu()
    local self_ref = self
    local items = {}
    local builtin_providers = ModelLists.getAllProviders()
    local custom_providers = self:getCustomProviders()
    local features = self.settings:readSetting("features") or {}
    local gui_keys = features.api_keys or {}

    -- Build unified list of all providers for sorting
    local all_providers = {}

    -- Add built-in providers
    for _i, provider in ipairs(builtin_providers) do
      local has_gui_key = gui_keys[provider] and gui_keys[provider] ~= ""
      local has_file_key = hasFileApiKey(provider)
      local status = ""
      if has_gui_key then
        status = " [set]"
      elseif has_file_key then
        status = " (file)"
      end

      table.insert(all_providers, {
        id = provider,
        display_name = provider:gsub("^%l", string.upper),
        status = status,
        is_custom = false,
      })
    end

    -- Add custom providers
    for _i, cp in ipairs(custom_providers) do
      local has_gui_key = gui_keys[cp.id] and gui_keys[cp.id] ~= ""
      local status = ""
      if has_gui_key then
        status = " [set]"
      elseif not cp.api_key_required then
        status = " (not required)"
      end

      table.insert(all_providers, {
        id = cp.id,
        display_name = cp.name,
        status = status,
        is_custom = true,
        api_key_optional = not cp.api_key_required,
      })
    end

    -- Sort alphabetically by display name (case-insensitive)
    table.sort(all_providers, function(a, b)
      return a.display_name:lower() < b.display_name:lower()
    end)

    -- Create menu items from sorted list
    for _i, prov in ipairs(all_providers) do
      local prov_copy = prov  -- Capture for closure
      local text = prov.is_custom and ("★ " .. prov.display_name .. prov.status) or (prov.display_name .. prov.status)

      table.insert(items, {
        text = text,
        keep_menu_open = true,
        callback = function()
          self_ref:showApiKeyDialog(prov_copy.id, prov_copy.display_name, prov_copy.api_key_optional)
        end,
      })
    end

    return items
  end

  -- Show dialog to enter/edit API key for a provider
  -- @param provider string: Provider ID
  -- @param display_name string: Display name (optional, defaults to capitalized provider)
  -- @param key_optional boolean: If true, shows hint that key is optional (for local servers)
  function AskGPT:showApiKeyDialog(provider, display_name, key_optional)
    local self_ref = self
    display_name = display_name or provider:gsub("^%l", string.upper)
    local features = self.settings:readSetting("features") or {}
    local gui_keys = features.api_keys or {}
    local current_key = gui_keys[provider] or ""
    local masked = maskApiKey(current_key)
    local has_file_key = hasFileApiKey(provider)

    -- Build hint text
    local hint_text
    if masked ~= "" then
      hint_text = T(_("Current: %1"), masked)
    elseif has_file_key then
      hint_text = _("Using key from apikeys.lua")
    elseif key_optional then
      hint_text = _("Optional - leave empty for local servers")
    else
      hint_text = _("Enter API key...")
    end

    local InputDialog = require("ui/widget/inputdialog")
    local input_dialog
    input_dialog = InputDialog:new{
      title = display_name .. " " .. _("API Key"),
      input = "",  -- Start empty, show hint with masked value
      input_hint = hint_text,
      input_type = "text",
      buttons = {
        {
          {
            text = _("Cancel"),
            id = "close",
            callback = function()
              UIManager:close(input_dialog)
            end,
          },
          {
            text = _("Clear"),
            enabled = current_key ~= "",
            callback = function()
              local f = self_ref.settings:readSetting("features") or {}
              f.api_keys = f.api_keys or {}
              f.api_keys[provider] = nil
              self_ref.settings:saveSetting("features", f)
              self_ref.settings:flush()
              UIManager:close(input_dialog)
              UIManager:show(InfoMessage:new{
                text = T(_("%1 API key cleared"), display_name),
                timeout = 2,
              })
            end,
          },
          {
            text = _("Save"),
            is_enter_default = true,
            callback = function()
              local new_key = input_dialog:getInputText()
              if new_key and new_key ~= "" then
                local f = self_ref.settings:readSetting("features") or {}
                f.api_keys = f.api_keys or {}
                -- Check if this is the user's first API key (before saving)
                local is_first_key = not hasAnyApiKeys(f.api_keys, provider)
                f.api_keys[provider] = new_key
                local message = T(_("%1 API key saved"), display_name)
                -- Auto-select provider if this is the first API key
                if is_first_key then
                  f.provider = provider
                  f.model = nil  -- Reset to new provider's default
                  message = T(_("%1 API key saved. %1 selected as provider."), display_name)
                end
                self_ref.settings:saveSetting("features", f)
                self_ref.settings:flush()
                self_ref:updateConfigFromSettings()
                UIManager:close(input_dialog)
                UIManager:show(InfoMessage:new{
                  text = message,
                  timeout = 2,
                })
              else
                UIManager:close(input_dialog)
              end
            end,
          },
        },
      },
    }
    UIManager:show(input_dialog)
    input_dialog:onShowKeyboard()
  end
end
