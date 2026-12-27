local _ = require("koassistant_gettext")
local ActionMenu = require("koassistant_ui.action_menu")
local Size = require("ui/size")
local ActionGrid = require("koassistant_ui.action_grid")
local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local TextWidget = require("ui/widget/textwidget")
local Device = require("device")
local Screen = Device.screen

return function(ChatGPTViewer)
  function ChatGPTViewer:showOwnedMenu(menu, trigger, options, parent)
    local owner = parent or self
    local on_close = menu.onCloseWidget
    menu.onCloseWidget = function(dialog)
      if self._actions_menu == dialog then self._actions_menu = parent end
      if on_close then on_close(dialog) end
    end
    ActionMenu.show(owner, menu, trigger, options)
    self._actions_menu = menu
  end

  function ChatGPTViewer:showActionsMenu(trigger, actions, menu_width, title, prefer_down, parent, rows_per_page, titlebar)
    if type(trigger) == "string" then
      trigger = self.button_table:getButtonById(trigger).dimen
    end
    local frame = self.frame.dimen
    local gap = Size.margin.default
    local menu
    local rows = {}
    for i, action_row in ipairs(actions) do
      rows[i] = {}
      for j, action in ipairs(action_row) do
        rows[i][j] = {
          id = action.id,
          text = action.text_func and action.text_func() or action.text,
          height = ActionGrid.buttonHeight(),
          align = action.align,
          width = action.width,
          font_bold = false,
          enabled = action.enabled,
          enabled_func = action.enabled_func,
          hold_callback = action.hold_callback,
          allow_hold_when_disabled = action.allow_hold_when_disabled,
          callback = function()
            local button = action.id and menu:getButtonById(action.id)
            local anchor = button and button.dimen:copy()
            if action.opens_submenu or action.keeps_menu_open then
              action.callback(anchor, menu)
            else
              ActionMenu.close(self)
              action.callback(anchor)
            end
          end,
        }
      end
    end
    menu = ButtonDialog:new{
      title = title,
      title_align = "left",
      width = math.min(menu_width, frame.w - 2 * gap),
      buttons = rows,
      rows_per_page = rows_per_page or not trigger and 6 or nil,
    }
    function menu:onCloseWidget()
      UIManager:setDirty(nil, function() return "ui", self.movable.dimen end)
    end
    local protected = {}
    if trigger and not parent then
      -- Keep the complete row of title-bar or toolbar controls visible.
      protected[1] = { x = frame.x, y = trigger.y, w = frame.w, h = trigger.h }
    end
    if parent then protected[#protected + 1] = parent:getContentSize() end
    self:showOwnedMenu(menu, trigger, {
      prefer_down = prefer_down,
      titlebar = titlebar,
      parents = protected,
      frames = parent and { frame },
    }, parent)
  end

  local function shortMenuLayout(title, buttons)
    local rows = {}
    local border = 2 * (Size.border.window + Size.padding.button + Size.margin.default)
    local heading = TextWidget:new{ text = title, face = ButtonDialog.info_face }
    local title_width = heading:getSize().w
        + 2 * (Size.border.window + Size.padding.button + ButtonDialog.info_padding + ButtonDialog.info_margin)
    heading:free()
    local width = math.max(Screen:scaleBySize(180), title_width)
    for _, button in ipairs(buttons) do
      local item = {}
      for key, value in pairs(button) do item[key] = value end
      item.align = "left"
      width = math.max(width, ActionGrid.labelWidth(item.text, false, item.align) + border)
      rows[#rows + 1] = { item }
    end
    return rows, width
  end

  function ChatGPTViewer:showShortMenu(trigger, title, buttons, prefer_down, parent, rows_per_page)
    local rows, width = shortMenuLayout(title, buttons)
    self:showActionsMenu(trigger, rows, width, title, prefer_down, parent, rows_per_page)
  end

  function ChatGPTViewer:showAdaptiveSubmenu(trigger, title, buttons, parent, rows_per_page)
    local frame = self.frame.dimen
    local layout = package.loaded.kindle_action_layout
    local rows, width = shortMenuLayout(title, buttons)
    if layout then
      local box = parent:getContentSize()
      local side_width = math.max(box.x - frame.x, frame.x + frame.w - box.x - box.w)
      if side_width < width + 2 * layout.frameClearance() then
        local max_width = math.min(frame.w - 2 * layout.frameClearance(), Screen:scaleBySize(440))
        rows, width = ActionGrid.layout(buttons, max_width)
      end
    end
    self:showActionsMenu(trigger, rows, width, title, false, parent, rows_per_page)
  end

  function ChatGPTViewer:bindAnswerNavigation()
    if not self:isExplainResult() then return end
    local top = self.button_table:getButtonById("top")
    local bottom = self.button_table:getButtonById("bottom")
    if not top or not bottom then return end
    local bar = self.scroll_text_w.v_scroll_bar
    local function update(button, enabled)
      if button.enabled == enabled then return end
      if enabled then button:enable() else button:disable() end
      if UIManager:isWidgetShown(self) then UIManager:setDirty(self, "ui", button.dimen) end
    end
    local set = bar.set
    bar.set = function(scrollbar, low, high)
      set(scrollbar, low, high)
      update(top, low > 0)
      update(bottom, high < 1)
    end
    bar:set(bar.low, bar.high)
  end

  function ChatGPTViewer:markChatSaved(autosave)
    local button = self.button_table and self.button_table:getButtonById("save_chat")
    if button then
      button:setText(autosave and _("Autosaved") or _("Saved"), button.width)
      button:disable()
      UIManager:setDirty(self, function()
        return "ui", button.dimen
      end)
    end
  end
end
