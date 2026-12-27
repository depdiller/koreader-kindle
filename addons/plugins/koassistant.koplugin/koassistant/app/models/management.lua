local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template

return function(items, self_ref, provider, custom_models)
  if items[#items] then items[#items].separator = true end

  -- Add custom model input option (now saves to list)
  table.insert(items, {
    text = _("Add custom model..."),
    keep_menu_open = false,  -- Close menu so dialog appears on top
    callback = function()
      -- Delay to let menu close first
      UIManager:scheduleIn(0.1, function()
        local InputDialog = require("ui/widget/inputdialog")
        local input_dialog
        input_dialog = InputDialog:new{
          title = _("Add Custom Model"),
          input = "",
          input_hint = _("e.g., claude-3-opus-20240229"),
          description = _("Enter the exact model identifier. It will be saved and selected."),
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
                text = _("Add"),
                is_enter_default = true,
                callback = function()
                  local new_model = input_dialog:getInputText()
                  if new_model and new_model ~= "" then
                    local success, err = self_ref:saveCustomModel(provider, new_model)
                    if success then
                      -- Select the new model
                      local f = self_ref.settings:readSetting("features") or {}
                      f.model = new_model
                      self_ref.settings:saveSetting("features", f)
                      self_ref.settings:flush()
                      self_ref:updateConfigFromSettings()
                      UIManager:show(Notification:new{
                        text = T(_("Added: %1"), new_model),
                        timeout = 1.5,
                      })
                    else
                      UIManager:show(Notification:new{
                        text = err or _("Failed to add model"),
                        timeout = 2,
                      })
                    end
                  end
                  UIManager:close(input_dialog)
                end,
              },
            },
          },
        }
        UIManager:show(input_dialog)
        input_dialog:onShowKeyboard()
      end)
    end,
  })

  -- Add manage custom models option (only if there are custom models)
  if #custom_models > 0 then
    table.insert(items, {
      text = T(_("Manage custom models (%1)..."), #custom_models),
      keep_menu_open = false,  -- Close menu so dialog appears on top
      callback = function()
        -- Delay to let menu close first
        UIManager:scheduleIn(0.1, function()
          self_ref:showManageCustomModelsMenu(provider)
        end)
      end,
    })
  end
end
