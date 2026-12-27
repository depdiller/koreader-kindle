local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Constants = require("koassistant_constants")

return function(AskGPT)
  -- Reset dictionary popup actions only
  function AskGPT:resetDictionaryPopupActions(touchmenu_instance)
    self.settings:delSetting("dictionary_popup_actions")
    self.settings:delSetting("_dictionary_popup_actions")
    self.settings:delSetting("_dismissed_dictionary_actions")
    self.settings:delSetting("_dismissed_dictionary_popup_actions")
    self.settings:flush()
    UIManager:show(Notification:new{
      text = _("Dictionary popup actions reset"),
      timeout = 2,
    })
    if touchmenu_instance then touchmenu_instance:updateItems() end
  end

  -- Reset highlight menu actions only
  function AskGPT:resetHighlightMenuActions(touchmenu_instance)
    self.settings:delSetting("highlight_menu_actions")
    self.settings:delSetting("_dismissed_highlight_actions")
    self.settings:delSetting("_dismissed_highlight_menu_actions")
    self.settings:flush()
    UIManager:show(Notification:new{
      text = _("Highlight menu actions reset (restart to apply)"),
      timeout = 2,
    })
    if touchmenu_instance then touchmenu_instance:updateItems() end
  end

  -- Reset file browser actions only
  function AskGPT:resetFileBrowserActions(touchmenu_instance)
    self.settings:delSetting("file_browser_actions")
    self.settings:delSetting("_dismissed_file_browser_actions")
    self.settings:flush()
    UIManager:show(Notification:new{
      text = _("File browser actions reset"),
      timeout = 2,
    })
    if touchmenu_instance then touchmenu_instance:updateItems() end
  end

  -- Reset quick actions only
  function AskGPT:resetQuickActions(touchmenu_instance)
    self.settings:delSetting("quick_actions_list")
    self.settings:delSetting("_dismissed_quick_actions")
    self.settings:flush()
    UIManager:show(Notification:new{
      text = _("Quick actions reset"),
      timeout = 2,
    })
    if touchmenu_instance then touchmenu_instance:updateItems() end
  end

  -- Reset input dialog actions (all 4 contexts)
  function AskGPT:resetInputDialogActions()
    self.settings:delSetting("input_book_actions")
    self.settings:delSetting("_dismissed_input_book_actions")
    self.settings:delSetting("input_book_fb_actions")
    self.settings:delSetting("_dismissed_input_book_fb_actions")
    self.settings:delSetting("input_highlight_actions")
    self.settings:delSetting("_dismissed_input_highlight_actions")
    self.settings:delSetting("input_xray_chat_actions")
    self.settings:delSetting("_dismissed_input_xray_chat_actions")
    self.settings:flush()
    UIManager:show(Notification:new{
      text = _("Input dialog actions reset"),
      timeout = 2,
    })
  end

  -- Reset QA panel utilities order and visibility
  function AskGPT:resetQaUtilities()
    self.settings:delSetting("qa_utilities_order")
    local features = self.settings:readSetting("features") or {}
    for _i, u in ipairs(Constants.QUICK_ACTION_UTILITIES) do
      features["qa_show_" .. u.id] = nil
    end
    self.settings:saveSetting("features", features)
    self.settings:flush()
  end

  -- Reset QS panel items order and visibility
  function AskGPT:resetQsItems()
    self.settings:delSetting("qs_items_order")
    local features = self.settings:readSetting("features") or {}
    for _i, id in ipairs(Constants.QS_ITEMS_DEFAULT_ORDER) do
      features["qs_show_" .. id] = nil
    end
    self.settings:saveSetting("features", features)
    self.settings:flush()
  end
end
