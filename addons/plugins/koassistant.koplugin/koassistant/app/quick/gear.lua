local ButtonDialog = require("ui/widget/buttondialog")
local UIManager = require("ui/uimanager")
local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local PromptsManager = require("koassistant_ui.prompts_manager")
local _ = require("koassistant_gettext")
local Gear = {}

local function show(dialog, items)
  local height = ActionGrid.buttonHeight()
  local chooser
  local rows = {}
  for i, item in ipairs(items) do
    rows[i] = {{
      text = item.text,
      height = height,
      align = "left",
      font_bold = false,
      callback = function()
        UIManager:close(chooser)
        item.callback()
      end,
    }}
  end
  chooser = ButtonDialog:new{ shrink_unneeded_width = true, buttons = rows }
  ActionMenu.show(dialog, chooser, dialog.title_bar.left_button.dimen, {
    prefer_down = true, titlebar = dialog.title_bar,
  })
end

local function alignmentItem(plugin, features, key, refresh)
  return {
    text = features[key] == true and _("Align Buttons ✓") or _("Align Buttons"),
    callback = function()
      local current = plugin.settings:readSetting("features") or {}
      if key == "qa_left_align" then
        current[key] = current[key] ~= true
      else
        current[key] = not current[key]
      end
      plugin.settings:saveSetting("features", current)
      plugin.settings:flush()
      plugin:updateConfigFromSettings()
      refresh()
    end,
  }
end

function Gear.settings(plugin, features, session)
  local dialog = session.dialog
  show(dialog, {
    {
      text = _("Sort Items"),
      callback = function()
        UIManager:close(dialog)
        PromptsManager:new(plugin):showQsItemsManager(nil, function()
          session.reopen()
        end)
      end,
    },
    alignmentItem(plugin, features, "qs_left_align", session.refresh),
  })
end

function Gear.actions(plugin, features, dialog)
  local function reopen()
    plugin:onKOAssistantQuickActions()
  end

  show(dialog, {
    {
      text = _("Panel Actions"),
      callback = function()
        UIManager:close(dialog)
        PromptsManager:new(plugin):showQuickActionsManager(reopen)
      end,
    },
    {
      text = _("Panel Utilities"),
      callback = function()
        UIManager:close(dialog)
        PromptsManager:new(plugin):showQaUtilitiesManager(nil, reopen)
      end,
    },
    alignmentItem(plugin, features, "qa_left_align", function()
      UIManager:close(dialog)
      reopen()
    end),
  })
end

return Gear
