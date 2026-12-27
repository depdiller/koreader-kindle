local ActionGrid = require("koassistant_ui.action_grid")
local Screen = require("device").screen
local Panel = {}

-- Denser than the regular popup dialogs, but still at least 8.5 mm per row.
local QUICK_PANEL_TOUCH_MM = 8.5

function Panel.maxWidth()
  return math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
end

function Panel.new(Dialog, buttons, font_size, options)
  local max_width = Panel.maxWidth()
  local rows, width = ActionGrid.layout(buttons, max_width, QUICK_PANEL_TOUCH_MM, font_size)
  options.width = math.min(max_width, math.max(width, Screen:scaleBySize(245)))
  options.buttons = rows
  return Dialog:new(options)
end

return Panel
