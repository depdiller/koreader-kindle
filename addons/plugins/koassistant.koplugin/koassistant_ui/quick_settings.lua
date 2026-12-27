local Device = require("device")
local Screen = Device.screen
local _ = require("koassistant_gettext")
local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local UIConstants = require("koassistant_ui.constants")

return function(AskGPT)
  --- Helper: Show a settings popup from menu items
  --- @param title string: Dialog title
  --- @param menu_items table: Array of menu items from build*Menu functions
  --- @param close_on_select boolean: If true, close popup after selection (default: true)
  function AskGPT:showQuickSettingsPopup(title, menu_items, close_on_select, on_close_callback, owner, trigger)
    local dialog
    local buttons = {}
    for _, item in ipairs(menu_items) do
      if item.text then
        local is_checked = item.checked_func and item.checked_func()
        buttons[#buttons + 1] = {
          text = is_checked and "✓ " .. item.text or item.text,
          callback = function()
            UIManager:close(dialog)
            if item.callback then item.callback() end
            if close_on_select == false then
              self:showQuickSettingsPopup(title, menu_items, false, on_close_callback, owner, trigger)
            elseif on_close_callback then
              on_close_callback()
            end
          end,
        }
      end
    end

    local max_width = math.min(Screen:scaleBySize(392), math.floor(Screen:getWidth() * 0.9))
    local rows, width = ActionGrid.layout(buttons, max_width)
    if not owner then
      rows[#rows + 1] = {{
        text = _("Close"),
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function() dialog:onClose() end,
      }}
    end
    dialog = ButtonDialog:new{
      title = title,
      title_align = "center",
      width = math.min(max_width, math.max(width, Screen:scaleBySize(230))),
      buttons = rows,
      rows_per_page = owner and 4 or nil,
      tap_close_callback = not owner and on_close_callback or nil,
    }
    if owner then
      ActionMenu.show(owner, dialog, trigger, { prefer_down = true })
    else
      self._quick_settings_dialog = dialog
      dialog.onCloseWidget = function(closing)
        if self._quick_settings_dialog == closing then self._quick_settings_dialog = nil end
        ButtonDialog.onCloseWidget(closing)
      end
      UIManager:show(dialog)
    end
  end

  function AskGPT:showQuickModelPicker(on_close)
    local Menu = require("ui/widget/menu")
    local TextViewer = require("ui/widget/textviewer")
    local items = self:buildModelMenu(true)
    local picker
    picker = Menu:new{
      title = _("Model"),
      item_table = items,
      width = UIConstants.DIALOG_WIDTH(),
      height = UIConstants.CHAT_HEIGHT(),
      items_max_lines = 2,
      onMenuSelect = function(menu, item)
        local function selectModel()
          item.callback()
          menu:onClose()
        end
        if ActionGrid.labelWidth(item.text) <= menu.width - 4 * Size.padding.large then
          selectModel()
          return
        end
        local details
        details = TextViewer:new{
          title = _("Model"),
          text = item.text,
          width = UIConstants.DIALOG_WIDTH(),
          height = UIConstants.CHAT_HEIGHT(),
          buttons_table = {{
            { text = _("Back"), callback = function() details:onClose() end },
            { text = _("Use model"), callback = function()
              details:onClose()
              selectModel()
            end },
          }},
        }
        UIManager:show(details)
      end,
      close_callback = on_close,
    }
    UIManager:show(picker)
  end
end
