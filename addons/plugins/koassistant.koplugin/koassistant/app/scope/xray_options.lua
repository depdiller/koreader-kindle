local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")

--- Show options (rename/delete) for a section X-Ray.
--- @param sec table: { key, label, data } from getSectionXrays
--- @param file string: Document file path
--- @param opts table|nil: Context opts for re-opening list
return function(self, sec, file, opts)
  local ActionCache = require("koassistant_action_cache")
  local ButtonDialog = require("ui/widget/buttondialog")
  local self_ref = self

  local options_dialog
  options_dialog = ButtonDialog:new{
    title = T(_("Section X-Ray: %1"), sec.label),
    buttons = {
      {{
        text = _("Delete"),
        callback = function()
          UIManager:close(options_dialog)
          local confirm_dialog
          confirm_dialog = ButtonDialog:new{
            title = T(_("Delete Section X-Ray: %1?"), sec.label),
            buttons = {
              {{
                text = _("Delete"),
                callback = function()
                  UIManager:close(confirm_dialog)
                  ActionCache.clear(file, sec.key)
                  self_ref._file_dialog_row_cache = { file = nil, rows = nil }
                  UIManager:show(Notification:new{
                    text = T(_("Section X-Ray '%1' deleted"), sec.label),
                    timeout = 2,
                  })
                end,
              }},
              {{
                text = _("Cancel"),
                callback = function()
                  UIManager:close(confirm_dialog)
                  self_ref:_showSectionXrayList(opts)
                end,
              }},
            },
          }
          UIManager:show(confirm_dialog)
        end,
      }},
      {{
        text = _("Cancel"),
        callback = function()
          UIManager:close(options_dialog)
          self_ref:_showSectionXrayList(opts)
        end,
      }},
    },
  }
  UIManager:show(options_dialog)
end
