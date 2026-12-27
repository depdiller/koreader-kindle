local _ = require("koassistant_gettext")
local ActionGrid = require("koassistant_ui.action_grid")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(AskGPT)
  -- Helper: Show options for a custom provider (on hold)
  function AskGPT:showCustomProviderOptions(provider)
    local self_ref = self
    local ButtonDialog = require("ui/widget/buttondialog")
    local ConfirmBox = require("ui/widget/confirmbox")

    -- Text for API key toggle
    local api_key_text
    if provider.api_key_required ~= false then
      api_key_text = _("API key: Required [tap to toggle]")
    else
      api_key_text = _("API key: Not required [tap to toggle]")
    end

    local buttons = {
      {{
        text = _("Edit provider..."),
        callback = function()
          UIManager:close(self_ref._provider_options_dialog)
          self_ref:showEditCustomProviderDialog(provider)
        end,
      }},
      {{
        text = api_key_text,
        callback = function()
          UIManager:close(self_ref._provider_options_dialog)
          local new_required = provider.api_key_required == false
          self_ref:updateCustomProvider(provider.id, {
            api_key_required = new_required,
          })
          local status = new_required and _("required") or _("not required")
          UIManager:show(Notification:new{
            text = T(_("API key: %1"), status),
            timeout = 1.5,
          })
        end,
      }},
      {{
        text = _("Remove provider"),
        callback = function()
          UIManager:close(self_ref._provider_options_dialog)
          UIManager:show(ConfirmBox:new{
            text = T(_("Remove custom provider '%1'?\n\nThis will also remove any custom models and API key for this provider."), provider.name),
            ok_callback = function()
              self_ref:removeCustomProvider(provider.id)
              UIManager:show(Notification:new{
                text = T(_("Removed: %1"), provider.name),
                timeout = 1.5,
              })
            end,
          })
        end,
      }},
      {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(self_ref._provider_options_dialog)
        end,
      }},
    }

    self._provider_options_dialog = ButtonDialog:new{
      title = provider.name,
      buttons = buttons,
    }
    UIManager:show(self._provider_options_dialog)
  end

  -- Local provider presets for quick setup
  -- All use OpenAI-compatible API format, no API key needed
  local LOCAL_PROVIDER_PRESETS = {
    { name = "LM Studio",     port = 1234, desc = _("Popular GUI, drag-and-drop models") },
    { name = "llama.cpp",     port = 8080, desc = _("Fast CLI server (llama-server)") },
    { name = "Jan",           port = 1337, desc = _("Desktop app, easy setup") },
    { name = "vLLM",          port = 8000, desc = _("Production-grade serving") },
    { name = "KoboldCpp",     port = 5001, desc = _("Optimized for creative writing") },
    { name = "LocalAI",       port = 8080, desc = _("Drop-in OpenAI replacement") },
  }

  -- Helper: Show local provider preset selection
  function AskGPT:showLocalProviderPresets()
    local self_ref = self
    local ButtonDialog = require("ui/widget/buttondialog")
    local Font = require("ui/font")
    local TextBoxWidget = require("ui/widget/textboxwidget")
    local height = ActionGrid.buttonHeight()

    local buttons = {}
    for _idx, preset in ipairs(LOCAL_PROVIDER_PRESETS) do
      table.insert(buttons, {{
        text = T("%1  (%2)", preset.name, T(_("port %1"), preset.port)),
        height = height,
        font_bold = false,
        callback = function()
          UIManager:close(self_ref._local_presets_dialog)
          self_ref:showAddCustomProviderDialog({
            name = preset.name,
            base_url = string.format("http://localhost:%d/v1/chat/completions", preset.port),
            api_key_required = false,
          })
        end,
      }})
    end
    table.insert(buttons, {{
      text = _("Cancel"),
      height = height,
      font_bold = false,
      callback = function()
        UIManager:close(self_ref._local_presets_dialog)
      end,
    }})

    local dialog = ButtonDialog:new{
      title = _("Select local provider"),
      use_info_style = false,
      buttons = buttons,
    }
    dialog:addWidget(TextBoxWidget:new{
      text = _("Pre-fills name and URL. Change 'localhost' to your server's IP if needed."),
      width = dialog:getAddedWidgetAvailableWidth(),
      face = Font:getFace("smallinfofont", 18),
      auto_para_direction = true,
      not_focusable = true,
    })
    self._local_presets_dialog = dialog
    UIManager:show(dialog)
  end
end
