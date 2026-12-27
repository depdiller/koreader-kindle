local Size = require("ui/size")
local ActionGrid = require("koassistant_ui.action_grid")
local _ = require("koassistant_gettext")
local UIManager = require("ui/uimanager")
local Notification = require("ui/widget/notification")
local ButtonTable = require("ui/widget/buttontable")

local function dictionaryRows(self, buttons, layout, dictionary_buttons)
  local height = ActionGrid.buttonHeight()
  for _, button in ipairs(dictionary_buttons) do
    button.height = height
  end
  if layout then
    local width = self.width - 2 * self.button_padding
    local row = layout.fit(dictionary_buttons, width)
    if row then
      buttons[#buttons + 1] = row
    else
      local reading_actions, other = {}, {}
      for _, action in ipairs(dictionary_buttons) do
        local group = (action.id == "vocab_add" or action.id == "open_in_chat") and reading_actions or other
        group[#group + 1] = action
      end
      for _, group in ipairs({ reading_actions, other }) do
        for _, fitted in ipairs(layout.toolbarRows(group, width)) do
          buttons[#buttons + 1] = fitted
        end
      end
    end
  elseif self._language_control then
    local width = self.width - 2 * self.button_padding
    local total = Size.line.medium * (#dictionary_buttons - 1)
    for _, button in ipairs(dictionary_buttons) do
      button.width = math.max(button.min_width or 0,
        button.text and ActionGrid.labelWidth(button.text, button.font_bold) or ActionGrid.target())
      total = total + button.width
    end
    if total > width then
      local split = #dictionary_buttons - 2
      buttons[#buttons + 1] = { unpack(dictionary_buttons, 1, split) }
      buttons[#buttons + 1] = { unpack(dictionary_buttons, split + 1) }
    else
      local extra = math.floor((width - total) / #dictionary_buttons)
      for _, button in ipairs(dictionary_buttons) do button.width = button.width + extra end
      buttons[#buttons + 1] = dictionary_buttons
    end
  else
    buttons[#buttons + 1] = dictionary_buttons
  end
end

local function readingRows(buttons, layout, chat_toolbar, navigation, toolbar_width)
  local chat_menu = chat_toolbar[4]
  local label = chat_menu.text
  chat_menu.text, chat_menu.icon = nil, "appbar.menu"
  chat_menu.label_padding = nil
  chat_menu.hold_callback = function()
    UIManager:show(Notification:new{ text = label })
  end
  local actions = { chat_toolbar[3], chat_toolbar[2], chat_toolbar[1], chat_menu }
  if navigation then
    local all = { actions[1], actions[2], navigation[1], navigation[2], actions[3], actions[4] }
    local row = layout.fit(all, toolbar_width)
    if row then
      buttons[#buttons + 1] = row
    else
      buttons[#buttons + 1] = layout.fit(navigation, toolbar_width)
      for _, toolbar_row in ipairs(layout.toolbarRows(actions, toolbar_width)) do
        buttons[#buttons + 1] = toolbar_row
      end
    end
  else
    for _, row in ipairs(layout.toolbarRows(actions, toolbar_width)) do
      buttons[#buttons + 1] = row
    end
  end
end

local function chatRows(self, buttons, layout, chat_toolbar, navigation)
  local chat_menu = chat_toolbar[4]
  local toolbar_width = self.width - 2 * self.button_padding
  for _, button in ipairs(chat_toolbar) do
    button.height = ActionGrid.buttonHeight()
  end
  local reply_width = ActionGrid.labelWidth(chat_toolbar[1].text, true)
  -- Save changes label without rebuilding the toolbar.
  local save_width = self._language_control and ActionGrid.labelWidth(chat_toolbar[2].text)
    or math.max(ActionGrid.labelWidth(_("Save")), ActionGrid.labelWidth(_("Saved")), ActionGrid.labelWidth(_("Autosaved")))
  local secondary_width = math.max(ActionGrid.labelWidth(chat_menu.text), ActionGrid.labelWidth(chat_toolbar[5].text))
  local sep = Size.line.medium
  local spare = toolbar_width - reply_width - save_width - 3 * secondary_width - 4 * sep
  if self._language_control and layout then
    readingRows(buttons, layout, chat_toolbar, navigation, toolbar_width)
  elseif self._language_control then
    local copy_button = chat_toolbar[3]
    local copy_width = ActionGrid.target()
    local extra = toolbar_width - reply_width - save_width - copy_width - secondary_width - 3 * sep
    if extra >= 0 then
      local share = math.floor(extra / 5)
      chat_toolbar[2].width = save_width + share
      copy_button.width = copy_width + share
      chat_toolbar[4].width = secondary_width + share
      buttons[#buttons + 1] = { copy_button, chat_toolbar[2], chat_toolbar[1], chat_toolbar[4] }
    else
      buttons[#buttons + 1] = { copy_button, chat_toolbar[2], chat_toolbar[4] }
      buttons[#buttons + 1] = { chat_toolbar[1] }
    end
  elseif spare >= 0 then
    if layout then chat_toolbar[3].width = ActionGrid.target() end
    chat_toolbar[1].width = reply_width + math.floor(spare / 5)
    chat_toolbar[2].width = save_width + math.floor(spare / 5)
    buttons[#buttons + 1] = chat_toolbar
  else
    if toolbar_width >= reply_width + save_width + sep then
      chat_toolbar[2].width = math.max(save_width, math.floor(toolbar_width / 2))
      buttons[#buttons + 1] = { chat_toolbar[1], chat_toolbar[2] }
    else
      buttons[#buttons + 1] = { chat_toolbar[1] }
      buttons[#buttons + 1] = { chat_toolbar[2] }
    end
    if layout then chat_toolbar[3].width = ActionGrid.target() end
    if toolbar_width >= 3 * secondary_width + 2 * sep then
      buttons[#buttons + 1] = { chat_toolbar[3], chat_toolbar[4], chat_toolbar[5] }
    else
      buttons[#buttons + 1] = { chat_toolbar[3], chat_toolbar[5] }
      buttons[#buttons + 1] = { chat_toolbar[4] }
    end
  end
end

return function(self, chat_toolbar, dictionary_buttons, simple_view_buttons, more, navigation, explain)
  local layout = package.loaded.kindle_action_layout
  local chat_menu = chat_toolbar[4]
  if layout then
    for _, trigger in ipairs({ chat_menu, more }) do
      trigger.font_size = 18
      trigger.label_padding = Size.padding.large
      layout.compactTrigger(trigger)
    end
    for _, row in ipairs({ chat_toolbar, dictionary_buttons }) do
      for _, button in ipairs(row) do
        button.font_size = button.font_size or 18
        button.font_bold = button.font_bold == true
      end
    end
  end

  local buttons = {}
  for _, row in ipairs(self.buttons_table or {}) do
    local copy = {}
    for _, button in ipairs(row) do
      local entry = {}
      for key, value in pairs(button) do
        entry[key] = value
      end
      copy[#copy + 1] = entry
    end
    buttons[#buttons + 1] = copy
  end
  if self.add_default_buttons or not self.buttons_table then
    -- Use minimal buttons in minimal mode, translate buttons in translate mode, simple view in simple mode, otherwise full default buttons
    if self.minimal_buttons then
      dictionaryRows(self, buttons, layout, dictionary_buttons)
    elseif self.simple_view then
      for _idx, row in ipairs(simple_view_buttons) do
        table.insert(buttons, row)
      end
    elseif self.translate_view then
      local toolbar = self:getTranslateToolbar()
      local rows = layout and layout.toolbarRows(toolbar, self.width - 2 * self.button_padding) or { toolbar }
      for _, row in ipairs(rows) do buttons[#buttons + 1] = row end
    else
      chatRows(self, buttons, layout, chat_toolbar, navigation)
    end
  end
  for _, row in ipairs(buttons) do
    if layout then layout.styleToolbar(row) end
    for i, button in ipairs(row) do
      button.font_bold = button.font_bold == true
      local next_button = row[i + 1]
      if next_button and (self.minimal_buttons or explain or self.translate_view
          or chat_menu.icon and (button == chat_toolbar[3] or next_button == chat_menu)) then
        button.no_vertical_sep = false
      end
    end
  end
  self.button_table = ButtonTable:new {
    width = self.width - 2 * self.button_padding,
    buttons = buttons,
    zero_sep = true,
    show_parent = self,
  }
end
