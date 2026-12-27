local Device = require("device")
local _ = require("koassistant_gettext")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local MultiInputDialog = require("ui/widget/multiinputdialog")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local Screen = Device.screen

return function(AskGPT)
  -- The default width follows the shorter side. In landscape the wrapped URL
  -- can push the action row under the keyboard, so use the available width.
  local function providerDialogWidth()
    if Screen:getWidth() > Screen:getHeight() then
      return Screen:getWidth() - 2 * (Size.margin.default + Size.border.window)
    end
  end

  -- Helper: Show dialog to add a new custom provider
  -- @param preset table: Optional pre-fill values {name, base_url, api_key_required}
  function AskGPT:showAddCustomProviderDialog(preset)
    local self_ref = self

    local dialog
    dialog = MultiInputDialog:new{
      title = preset and T(_("Add: %1"), preset.name) or _("Add Custom Provider"),
      width = providerDialogWidth(),
      fields = {
        {
          text = preset and preset.name or "",
          hint = _("Provider name (e.g., LM Studio)"),
        },
        {
          text = preset and preset.base_url or "",
          hint = _("Base URL (e.g., http://localhost:1234/v1/chat/completions)"),
        },
        {
          text = "",
          hint = _("Default model name (optional)"),
        },
      },
      buttons = {
        {
          {
            text = _("Cancel"),
            id = "close",
            callback = function()
              UIManager:close(dialog)
            end,
          },
          {
            text = _("Add"),
            callback = function()
              local fields = dialog:getFields()
              local name = fields[1]
              local base_url = fields[2]
              local default_model = fields[3]

              local success, result = self_ref:saveCustomProvider({
                name = name,
                base_url = base_url,
                default_model = default_model,
                api_key_required = preset and preset.api_key_required,
              })

              if success then
                UIManager:close(dialog)
                UIManager:show(Notification:new{
                  text = T(_("Added provider: %1"), name),
                  timeout = 1.5,
                })
              else
                UIManager:show(Notification:new{
                  text = result,
                  timeout = 2,
                })
              end
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
  end

  -- Helper: Show dialog to edit a custom provider
  function AskGPT:showEditCustomProviderDialog(provider)
    local self_ref = self

    local dialog
    dialog = MultiInputDialog:new{
      title = T(_("Edit: %1"), provider.name),
      width = providerDialogWidth(),
      fields = {
        {
          text = provider.name or "",
          hint = _("Provider name"),
        },
        {
          text = provider.base_url or "",
          hint = _("Base URL"),
        },
        {
          text = provider.default_model or "",
          hint = _("Default model name (optional)"),
        },
      },
      buttons = {
        {
          {
            text = _("Cancel"),
            id = "close",
            callback = function()
              UIManager:close(dialog)
            end,
          },
          {
            text = _("Save"),
            callback = function()
              local fields = dialog:getFields()
              local name = fields[1]
              local base_url = fields[2]
              local default_model = fields[3]

              if name == "" then
                UIManager:show(Notification:new{
                  text = _("Provider name is required"),
                  timeout = 2,
                })
                return
              end

              if base_url == "" then
                UIManager:show(Notification:new{
                  text = _("Base URL is required"),
                  timeout = 2,
                })
                return
              end

              self_ref:updateCustomProvider(provider.id, {
                name = name,
                base_url = base_url,
                default_model = default_model,
              })

              UIManager:close(dialog)
              UIManager:show(Notification:new{
                text = T(_("Updated: %1"), name),
                timeout = 1.5,
              })
            end,
          },
        },
      },
    }
    UIManager:show(dialog)
    dialog:onShowKeyboard()
  end
end
