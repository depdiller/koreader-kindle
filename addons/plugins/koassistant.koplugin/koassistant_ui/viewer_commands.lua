local Device = require("device")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local Screen = Device.screen
local Size = require("ui/size")
local ActionGrid = require("koassistant_ui.action_grid")
local T = require("ffi/util").template

local Commands = {}

function Commands.chat(self, chat_toolbar, chat_actions, selection, explain)
  local navigation = explain and table.remove(chat_actions)
  if navigation then
    for i, button in ipairs(navigation) do
      local label = i == 1 and _("Go to beginning") or _("Go to end")
      button.text = i == 1 and "⇱" or "⇲"
      button.enabled = false
      button.hold_callback = function()
        UIManager:show(Notification:new{ text = label, timeout = 2 })
      end
    end
  end
  if self._language_control then
    table.remove(chat_actions, 1)
    local settings = {{
      text = _("View settings…"),
      id = "view_settings",
      opens_submenu = true,
      callback = function(anchor, parent) self:showViewerSettings(anchor, parent) end,
    }}
    if explain then
      settings[#settings + 1] = self:getRegenerateAction()
    elseif not self._show_sent_book_text then
      settings[#settings + 1] = {
        text = _("Request options…"),
        id = "request_options",
        enabled = selection and selection ~= "",
        callback = function() self:showAttachedPassage() end,
      }
    end
    if self._show_sent_book_text and not Device:isTouchDevice() then
      settings[#settings + 1] = self:getSentBookTextAction()
    end
    table.insert(chat_actions, 1, settings)
  end
  chat_toolbar[4] = {
    text = _("More…"),
    id = "chat_actions",
    callback = function()
      local max_width = math.min(self.frame.dimen.w - 2 * Size.margin.default, Screen:scaleBySize(440))
      if not self._language_control then
        self:showActionsMenu("chat_actions", chat_actions, math.min(max_width, Screen:scaleBySize(356)))
        return
      end
      local actions = {}
      for _, row in ipairs(chat_actions) do
        for _, item in ipairs(row) do
          item.text = item.text_func and item.text_func() or item.text
          actions[#actions + 1] = item
        end
      end
      local rows, width = ActionGrid.layout(actions, max_width)
      self:showActionsMenu("chat_actions", rows, width)
    end,
  }
  chat_toolbar[5] = {
    text = _("Close"),
    id = "close",
    callback = function()
      self:onClose()
    end,
    hold_callback = self.default_hold_callback,
  }
  return navigation
end

local function installSave(self, chat_toolbar, dictionary_actions, dictionary_buttons, definition_result)
  if self._language_control then
    local destinations = self:getSaveDestinations()
    local save = {
      text = #destinations == 1 and destinations[1].text or #destinations > 1 and _("Save…") or _("Save"),
      id = "save_destinations",
      enabled = #destinations > 0,
      opens_submenu = #destinations > 1 or destinations[1] and destinations[1].opens_submenu,
      callback = function(anchor, parent)
        local actions = self:getSaveDestinations()
        local trigger = anchor or self.button_table:getButtonById("save_destinations").dimen
        if #actions == 1 then
          actions[1].callback(trigger:copy(), parent)
        elseif #actions > 1 then
          if parent then
            self:showAdaptiveSubmenu(trigger, _("Save reply"), actions, parent)
          else
            self:showShortMenu(trigger, _("Save reply"), actions)
          end
        end
      end,
    }
    chat_toolbar[2] = save
    if definition_result then
      table.insert(dictionary_actions, 1, save)
    else
      table.insert(dictionary_buttons, 2, save)
    end
  end
end

function Commands.dictionary(self, chat_toolbar, dictionary_actions, dictionary_buttons, definition_result)
  installSave(self, chat_toolbar, dictionary_actions, dictionary_buttons, definition_result)
  local available = {}
  for _, action in ipairs(dictionary_actions) do
    if action.enabled then
      if action.text_func then action.text = action.text_func() end
      available[#available + 1] = action
    end
  end
  local can_view_vocabulary = self:isDefinitionView() and self:getVocabularyWord() and package.loaded.vocab_notes
  local more = {
    id = "dictionary_actions",
    text = _("More…"),
    callback = function()
      local actions = {}
      for _, action in ipairs(available) do
        if action.text_func then action.text = action.text_func() end
        actions[#actions + 1] = action
      end
      if can_view_vocabulary then
        local count = #self:getVocabularyCards()
        if count > 0 then
          actions[#actions + 1] = {
            id = "vocab_view",
            text = count == 1 and _("View card") or T(_("View cards (%1)"), count),
            callback = function() self:openVocabularyCards() end,
          }
        end
      end
      local max_width = math.min(Screen:scaleBySize(356), self.frame.dimen.w - 2 * Size.margin.default)
      local rows, menu_width = ActionGrid.layout(actions, max_width)
      self:showActionsMenu("dictionary_actions", rows, menu_width)
    end,
  }
  local control = can_view_vocabulary and more or ActionGrid.actionOrMenu(available, more)
  if control then
    if control.opens_submenu then
      local callback = control.callback
      control.callback = function() callback(self.button_table:getButtonById(control.id).dimen:copy()) end
    end
    table.insert(dictionary_buttons, control)
  end

  return more
end

return Commands
