-- Keep KOReader dependency initialization in its original order across the UI adapters.
require("ui/bidi")
require("ffi/blitbuffer")
require("ui/widget/button")
require("ui/widget/buttondialog")
require("ui/widget/buttontable")
require("ui/widget/container/centercontainer")
require("ui/widget/checkbutton")
require("device")
require("logger")
require("ui/geometry")
require("ui/font")
require("ui/widget/container/framecontainer")
require("ui/gesturerange")
require("ui/widget/horizontalgroup")
require("ui/widget/horizontalspan")
require("ui/widget/infomessage")
require("ui/widget/container/inputcontainer")
require("ui/widget/inputdialog")
require("ui/widget/container/movablecontainer")
require("ui/widget/notification")
require("ui/widget/scrolltextwidget")
require("ui/widget/scrollhtmlwidget")
require("ui/size")
require("ui/widget/textboxwidget")
require("ui/widget/textwidget")
require("ui/widget/textviewer")
require("ui/widget/titlebar")
require("ui/uimanager")
require("ui/widget/verticalgroup")
require("ui/widget/container/widgetcontainer")
require("ffi/util")
local util = require("util")
local _ = require("koassistant_gettext")
require("apps/filemanager/lib/md")
require("ui/widget/spinwidget")
require("koassistant_ui.constants")
require("koassistant_ui.action_grid")
require("koassistant_ui.action_menu")
require("koassistant_ui.request_scroll")
require("koassistant_languages")

local addHtmlBidiAttributes = require("koassistant.viewer.html_direction")
local getLatestResponse = require("koassistant.viewer.direction").latest
local markPassage = require("koassistant.viewer.direction").mark
local showChoiceDialog = require("koassistant.viewer.picker").choice
local showContentPicker = require("koassistant.viewer.picker").content

return function(plugin_dir)
  local ChatGPTViewer = require("koassistant.viewer.class")()

  require("koassistant_ui.viewer_menu")(ChatGPTViewer)
  require("koassistant_ui.viewer_vocabulary")(ChatGPTViewer, getLatestResponse)
  require("koassistant_ui.viewer_translation")(ChatGPTViewer, showContentPicker)
  require("koassistant_ui.viewer_language")(ChatGPTViewer)

  local Request = require("koassistant_request")
  ChatGPTViewer.nearbyDefaultKey = Request.nearbyDefaultKey
  ChatGPTViewer.setRequestNearby = Request.setRequestNearby

  function ChatGPTViewer.hasNearbyText(selection, nearby)
    return Request.hasNearbyText(selection, nearby, util.trim)
  end

  function ChatGPTViewer:rerunAction(action, update_features)
    local config = self.configuration
    local request, selected = Request.rerun(config, action)
    if update_features then update_features(request.features) end
    require("koassistant_dialogs").executeDirectAction(config._rerun_ui, selected,
      self.original_highlighted_text, request, config._rerun_plugin, self)
  end

  function ChatGPTViewer:isExplainResult()
    local action = self.configuration._rerun_action
    return action and action.id == "explain" and self.title ~= _("Chat")
  end

  require("koassistant_ui.viewer_header")
  require("koassistant_ui.viewer_toolbar")
  require("koassistant_ui.passage_preview")

  require("koassistant_ui.viewer_actions")
  require("koassistant_ui.viewer_commands")
  require("koassistant.viewer.layout")(ChatGPTViewer, plugin_dir)

  ChatGPTViewer.closeComposerOverlay = require("koassistant_ui.composer_overlay").close
  require("koassistant_ui.request_view")
  require("koassistant_ui.request_options")(ChatGPTViewer, markPassage, addHtmlBidiAttributes)
  require("koassistant_ui.reading_actions")(ChatGPTViewer)
  require("koassistant_ui.request_failure")(ChatGPTViewer, showChoiceDialog)
  require("koassistant_ui.reply_composer").install(ChatGPTViewer)
  require("koassistant.viewer.scroll")(ChatGPTViewer)
  require("koassistant.viewer.size")(ChatGPTViewer)
  require("koassistant.viewer.events")(ChatGPTViewer)
  require("koassistant.viewer.expand")(ChatGPTViewer)
  require("koassistant.viewer.selection")(ChatGPTViewer)
  require("koassistant.viewer.notebook")(ChatGPTViewer)
  require("koassistant.viewer.update")(ChatGPTViewer)
  require("koassistant.viewer.rendering")(ChatGPTViewer)
  require("koassistant.viewer.regenerate")(ChatGPTViewer)
  require("koassistant.viewer.export")(ChatGPTViewer)
  require("koassistant.viewer.visibility")(ChatGPTViewer)
  require("koassistant.viewer.reasoning")(ChatGPTViewer)
  require("koassistant.viewer.state")(ChatGPTViewer)
  require("koassistant_ui.viewer_settings")(ChatGPTViewer)
  return ChatGPTViewer
end
