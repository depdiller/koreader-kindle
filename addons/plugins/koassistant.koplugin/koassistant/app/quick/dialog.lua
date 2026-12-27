local Device = require("device")
local Screen = Device.screen
local UIManager = require("ui/uimanager")
local FocusManager = require("ui/widget/focusmanager")
local ActionGrid = require("koassistant_ui.action_grid")
local ActionMenu = require("koassistant_ui.action_menu")
local util = require("util")

local function bindDismissal(self, Geom, GestureRange)
  if Device:hasKeys() then
    local back_group = util.tableDeepCopy(Device.input.group.Back)
    if Device:hasFewKeys() then
      table.insert(back_group, "Left")
    else
      table.insert(back_group, "Menu")
    end
    self.key_events.Close = { { back_group } }
  end
  if Device:isTouchDevice() then
    self.ges_events.TapClose = {
      GestureRange:new{
        ges = "tap",
        range = Geom:new{ x = 0, y = 0, w = Screen:getWidth(), h = Screen:getHeight() },
      }
    }
  end
end

local function buildButtons(self, Size, ButtonTable)
  local content_width = self.width - 2 * Size.border.window - 2 * Size.padding.button
  local layout = package.loaded.kindle_action_layout
  if layout then
    for _, row in ipairs(self.buttons) do
      local button = row[1]
      if #row == 1 and ActionGrid.labelWidth(button.text, false, button.align, button.font_size) > content_width then
        button.width = content_width
        layout.wrapLabel(button, 3)
      end
    end
  end
  self.buttontable = ButtonTable:new{
    buttons = self.buttons,
    width = content_width,
    show_parent = self,
  }
  if layout then layout.installWrappedLabels(self) end
  return self.buttontable:getSize().w
end

local function scrollContent(self, Size, Geom, VerticalGroup, buttontable_width, titlebar)
  local max_height = Screen:getHeight() - 2 * Size.padding.buttontable
                     - 2 * Size.margin.default - titlebar:getSize().h
  local content
  if self.buttontable:getSize().h > max_height then
    local ScrollableContainer = require("ui/widget/container/scrollablecontainer")
    local VerticalSpan = require("ui/widget/verticalspan")
    self.buttontable:setupGridScrollBehaviour()
    local step_scroll_grid = self.buttontable:getStepScrollGrid()
    local row_height = step_scroll_grid[1].bottom + 1 - step_scroll_grid[1].top
    max_height = row_height * math.floor(max_height / row_height)
    self.cropping_widget = ScrollableContainer:new{
      dimen = Geom:new{
        w = buttontable_width + ScrollableContainer:getScrollbarWidth(),
        h = max_height,
      },
      show_parent = self,
      step_scroll_grid = step_scroll_grid,
      self.buttontable,
    }
    content = VerticalGroup:new{
      VerticalSpan:new{ width = Size.padding.buttontable },
      self.cropping_widget,
      VerticalSpan:new{ width = Size.padding.buttontable },
    }
  else
    content = self.buttontable
  end
  return content
end

local function init(self)
  local ButtonTable = require("ui/widget/buttontable")
  local TitleBar = require("ui/widget/titlebar")
  local Blitbuffer = require("ffi/blitbuffer")
  local CenterContainer = require("ui/widget/container/centercontainer")
  local Font = require("ui/font")
  local FrameContainer = require("ui/widget/container/framecontainer")
  local Geom = require("ui/geometry")
  local GestureRange = require("ui/gesturerange")
  local MovableContainer = require("ui/widget/container/movablecontainer")
  local Size = require("ui/size")
  local VerticalGroup = require("ui/widget/verticalgroup")

  if not self.width then
    self.width = math.floor(math.min(Screen:getWidth(), Screen:getHeight()) * 0.9)
  end

  bindDismissal(self, Geom, GestureRange)
  local buttontable_width = buildButtons(self, Size, ButtonTable)
  self.title_bar = TitleBar:new{
    width = buttontable_width,
    title = self.title or "",
    title_face = Font:getFace("infofont", 20),
    left_icon = self.left_icon or "appbar.settings",
    left_icon_tap_callback = self.left_icon_tap_callback or function() end,
    close_callback = function() self:onClose() end,
    with_bottom_line = true,
    bottom_line_color = Blitbuffer.COLOR_GRAY,
    show_parent = self,
  }
  local titlebar = self.title_bar
  local content = scrollContent(self, Size, Geom, VerticalGroup, buttontable_width, titlebar)

  self.movable = MovableContainer:new{
    FrameContainer:new{
      background = Blitbuffer.COLOR_WHITE,
      bordersize = Size.border.window,
      radius = Size.radius.window,
      padding = Size.padding.button,
      padding_top = 0,
      padding_bottom = 0,
      VerticalGroup:new{
        titlebar,
        content,
      },
    }
  }

  self.layout = self.buttontable.layout
  self.buttontable.layout = nil

  self[1] = CenterContainer:new{
    dimen = Screen:getSize(),
    self.movable,
  }
end

-- Quick Settings and Quick Actions share a movable title bar and dismissal rules.
return function()
  local TitledButtonDialog = FocusManager:extend{}
  TitledButtonDialog.init = init

  function TitledButtonDialog:onShow()
    UIManager:setDirty(self, function()
      return "ui", self.movable.dimen
    end)
  end

  function TitledButtonDialog:onCloseWidget()
    ActionMenu.close(self)
    UIManager:setDirty(nil, function()
      return "flashui", self.movable.dimen
    end)
  end

  function TitledButtonDialog:onClose()
    if self.close_callback then
      self.close_callback()
    end
    UIManager:close(self)
    return true
  end

  function TitledButtonDialog:onTapClose(arg, ges)
    if ges.pos:notIntersectWith(self.movable.dimen) then
      self:onClose()
    end
    return true
  end

  function TitledButtonDialog:paintTo(...)
    FocusManager.paintTo(self, ...)
    self.dimen = self.movable.dimen
  end

  return TitledButtonDialog
end
