local Constants = require("koassistant_constants")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Gear = require("koassistant.app.quick.gear")
local Panel = require("koassistant.app.quick.panel")
local addChoices = require("koassistant.app.quick.choices")
local addControls = require("koassistant.app.quick.controls")

local QUICK_SETTINGS_FONT_SIZE = 18

-- Each panel owns its dismissal state and the return path from child dialogs.
local function openSession(plugin, on_close_callback)
  local session = {}
  local leaving = false

  function session.leave()
    leaving = true
    UIManager:close(session.dialog)
  end

  function session.dismiss()
    if not leaving and on_close_callback then
      on_close_callback()
    end
  end

  function session.reopen(offset)
    plugin:onKOAssistantAISettings(on_close_callback, offset)
  end

  function session.refresh()
    session.leave()
    session.reopen()
  end

  function session.choices(id, title, choices)
    local dialog = session.dialog
    local trigger = dialog.buttontable:getButtonById(id).dimen
    plugin:showQuickSettingsPopup(title, choices, true, function()
      local offset = dialog.cropping_widget and dialog.cropping_widget:getScrolledOffset()
      session.leave()
      session.reopen(offset)
    end, dialog, trigger)
  end

  return session
end

local function addNavigation(buttons, plugin, session, E)
  local function launch(text, method)
    return {
      text = text,
      callback = function()
        session.leave()
        plugin[method](plugin)
      end,
    }
  end

  buttons.chat_history = launch(E("\u{1F4DC}", _("Chat History")), "showChatHistory")
  buttons.browse_notebooks = launch(E("\u{1F4D3}", _("Browse Notebooks")), "onKOAssistantBrowseNotebooks")
  buttons.browse_artifacts = launch(E("\u{1F4E6}", _("Browse Artifacts")), "onKOAssistantBrowseArtifacts")
  buttons.multi_book_actions = launch(E("\u{1F4DA}", _("Multi-Book Actions")), "showMultiBookPicker")
  buttons.general_chat = launch(E("\u{1F5E8}\u{FE0F}", _("General Chat/Action")), "startGeneralChat")
  buttons.continue_last_chat = launch(E("\u{21A9}\u{FE0F}", _("Continue Last Chat")), "onKOAssistantContinueLastOpened")
  buttons.manage_actions = launch(E("\u{1F527}", _("Manage Actions")), "showPromptsManager")
  buttons.more_settings = launch(E("\u{2699}\u{FE0F}", _("More Settings...")), "onKOAssistantSettings")

  if plugin.ui and plugin.ui.document then
    buttons.new_book_chat = launch(E("\u{1F4AC}", _("Book Chat/Action")), "onKOAssistantBookChat")
    buttons.quick_actions = launch(E("\u{26A1}", _("Quick Actions...")), "onKOAssistantQuickActions")
  end
end

local function orderedButtons(button_defs, order, features)
  local buttons = {}
  for _, id in ipairs(order) do
    local button = button_defs[id]
    local enabled = features["qs_show_" .. id]
    if (enabled == nil or enabled) and button then
      button.id = id
      if features.qs_left_align == true then button.align = "left" end
      buttons[#buttons + 1] = button
    end
  end
  return buttons
end

return function(plugin, Dialog, on_close_callback, scroll_offset)
  local SpinWidget = require("ui/widget/spinwidget")
  local features = plugin.settings:readSetting("features") or {}
  local enable_emoji = features.enable_emoji_panel_icons == true
  local function E(emoji, text)
    return Constants.getEmojiText(emoji, text, enable_emoji)
  end

  local session = openSession(plugin, on_close_callback)
  local definitions = {}
  addChoices(definitions, plugin, features, session, E)
  addControls(definitions, plugin, features, session, E, SpinWidget)
  addNavigation(definitions, plugin, session, E)

  local buttons = orderedButtons(definitions, plugin.action_service:getQsItemsOrder(), features)
  local dialog = Panel.new(Dialog, buttons, QUICK_SETTINGS_FONT_SIZE, {
    title = _("Quick Settings"),
    left_icon_tap_callback = function()
      Gear.settings(plugin, features, session)
    end,
    close_callback = session.dismiss,
  })
  session.dialog = dialog
  if scroll_offset and dialog.cropping_widget then
    dialog.cropping_widget:setScrolledOffset(scroll_offset)
  end
  UIManager:show(dialog)
  return true
end
