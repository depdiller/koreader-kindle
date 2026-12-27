local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local T = require("ffi/util").template
local Languages = require("koassistant_languages")

return function(AskGPT)
  -- Build primary language picker menu
  function AskGPT:buildPrimaryLanguageMenu()
    local self_ref = self
    local features = self.settings:readSetting("features") or {}

    -- Use new array format, fall back to old string format
    local languages = features.interaction_languages
    if not languages or #languages == 0 then
      local user_languages = features.user_languages or ""
      if user_languages == "" then
        return {
          {
            text = _("Set your languages first"),
            enabled = false,
          },
        }
      end
      languages = {}
      for lang in user_languages:gmatch("([^,]+)") do
        local trimmed = lang:match("^%s*(.-)%s*$")
        if trimmed ~= "" then
          table.insert(languages, trimmed)
        end
      end
    end

    if #languages == 0 then
      return {
        {
          text = _("Set your languages first"),
          enabled = false,
        },
      }
    end

    local menu_items = {}

    for i, lang in ipairs(languages) do
      local is_first = (i == 1)
      local lang_copy = lang  -- Capture for closure
      local lang_display = Languages.getDisplay(lang)

      table.insert(menu_items, {
        text = is_first and lang_display .. " " .. _("(default)") or lang_display,
        checked_func = function()
          return lang_copy == self_ref:getEffectivePrimaryLanguage()
        end,
        radio = true,
        callback = function()
          local f = self_ref.settings:readSetting("features") or {}
          if is_first then
            -- First language = clear override (use default)
            f.primary_language = nil
          else
            f.primary_language = lang_copy
          end
          self_ref.settings:saveSetting("features", f)
          self_ref.settings:flush()
          -- Show toast confirmation
          UIManager:show(Notification:new{
            text = T(_("Primary: %1"), Languages.getDisplay(lang_copy)),
            timeout = 1.5,
          })
        end,
        keep_menu_open = true,
      })
    end

    return menu_items
  end
end
