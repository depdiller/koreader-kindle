local _ = require("koassistant_gettext")
local InfoMessage = require("ui/widget/infomessage")
local UIManager = require("ui/uimanager")

local function isProviderTrusted(features)
  local provider = features.provider
  if not provider then return false end
  for _idx, trusted_id in ipairs(features.trusted_providers or {}) do
    if trusted_id == provider then return true end
  end
  return false
end

local function actionBlock(action, requirement)
  if requirement == "book_text" and action.use_book_text == false then
    return _("Text extraction is disabled for this action. Re-enable it in the Action Manager.")
  end
  if requirement == "highlights" and not action.use_highlights and not action.use_annotations then
    return _("This action requires highlight or annotation data, but data access is disabled for this action.\n\nRe-enable in Action Manager (hold the action → Edit).")
  end
end

local function privacyBlock(features, requirement)
  if requirement == "book_text" and features.enable_book_text_extraction ~= true
      and not isProviderTrusted(features) then
    return _("Text extraction is required to generate this artifact.\n\nEnable it in Settings → Privacy & Data → Text Extraction.")
  end
  if requirement == "highlights" and features.enable_highlights_sharing ~= true
      and features.enable_annotations_sharing ~= true and not isProviderTrusted(features) then
    return _("This action requires access to your highlights or annotations.\n\nEnable sharing in Settings → Privacy & Data.")
  end
end

-- Check each action gate before accessing the corresponding privacy settings.
-- Trusted providers bypass global privacy settings only.
return function(self, action)
  if not action.requires then
    return false
  end
  local features
  local hint = action.blocked_hint and ("\n\n" .. action.blocked_hint) or ""
  for _idx, req in ipairs(action.requires) do
    if req == "book_text" or req == "highlights" then
      local message = actionBlock(action, req)
      if not message then
        features = features or (self.settings and self.settings:readSetting("features") or {})
        message = privacyBlock(features, req)
      end
      if message then
        UIManager:show(InfoMessage:new{ text = message .. hint })
        return true
      end
    end
  end
  return false
end
