local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")

return function(AskGPT)
  -- Privacy preset: Default (recommended balance)
  function AskGPT:applyPrivacyPresetDefault(touchmenu_instance)
    local f = self.settings:readSetting("features") or {}
    -- Default: personal content private, basic context shared
    f.enable_highlights_sharing = false
    f.enable_annotations_sharing = false
    f.enable_notebook_sharing = false
    f.enable_progress_sharing = true
    f.enable_stats_sharing = true
    f.enable_book_text_extraction = false
    self.settings:saveSetting("features", f)
    self.settings:flush()
    self:updateConfigFromSettings()
    if touchmenu_instance then
      touchmenu_instance:updateItems()
    end
    UIManager:show(Notification:new{
      text = _("Default: Personal content private, basic context shared"),
      timeout = 2,
    })
  end

  -- Privacy preset: Minimal (maximum privacy)
  function AskGPT:applyPrivacyPresetMinimal(touchmenu_instance)
    local f = self.settings:readSetting("features") or {}
    -- Disable all extended data sharing
    f.enable_highlights_sharing = false
    f.enable_annotations_sharing = false
    f.enable_notebook_sharing = false
    f.enable_progress_sharing = false
    f.enable_stats_sharing = false
    f.enable_book_text_extraction = false
    self.settings:saveSetting("features", f)
    self.settings:flush()
    self:updateConfigFromSettings()
    if touchmenu_instance then
      touchmenu_instance:updateItems()
    end
    UIManager:show(Notification:new{
      text = _("Minimal: All extended sharing disabled"),
      timeout = 2,
    })
  end

  -- Privacy preset: Full (enable all sharing except book text)
  function AskGPT:applyPrivacyPresetFull(touchmenu_instance)
    local f = self.settings:readSetting("features") or {}
    -- Enable all data sharing (except book text which has cost implications)
    f.enable_highlights_sharing = true
    f.enable_annotations_sharing = true
    f.enable_notebook_sharing = true
    f.enable_progress_sharing = true
    f.enable_stats_sharing = true
    -- Note: enable_book_text_extraction not touched - user must enable manually
    self.settings:saveSetting("features", f)
    self.settings:flush()
    self:updateConfigFromSettings()
    if touchmenu_instance then
      touchmenu_instance:updateItems()
    end
    UIManager:show(Notification:new{
      text = _("Full: All data sharing enabled (Text extraction must be enabled separately)"),
      timeout = 2,
    })
  end
end
