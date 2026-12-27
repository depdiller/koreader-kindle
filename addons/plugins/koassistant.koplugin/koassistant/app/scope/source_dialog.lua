local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local sourceRows = require("koassistant.app.scope.source_rows")
local Blitbuffer = require("ffi/blitbuffer")
local ButtonTable = require("ui/widget/buttontable")
local CenterContainer = require("ui/widget/container/centercontainer")
local Font = require("ui/font")
local FrameContainer = require("ui/widget/container/framecontainer")
local Geom = require("ui/geometry")
local GestureRange = require("ui/gesturerange")
local MovableContainer = require("ui/widget/container/movablecontainer")
local RadioButtonTable = require("ui/widget/radiobuttontable")
local Size = require("ui/size")
local TextWidget = require("ui/widget/textwidget")
local TitleBar = require("ui/widget/titlebar")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")

local function title(action_name, action, plugin)
  -- Title: show progress for position-relevant actions (e.g. "Recap (to 55%)")
  local popup_title = action_name
  if action.use_reading_progress and plugin.ui and plugin.ui.document then
    local ContextExtractor = require("koassistant_context_extractor")
    local extractor = ContextExtractor:new(plugin.ui)
    local progress = extractor:getReadingProgress()
    if progress.decimal < 1.0 then
      popup_title = action_name .. " (" .. T(_("to %1"), progress.formatted) .. ")"
    end
  end
  return popup_title
end

local function wrap(content, title_bar, screen_width, screen_height)
  -- Wrap in dialog frame
  local widget_frame = FrameContainer:new{
    radius = Size.radius.window,
    padding = Size.padding.large,
    margin = 0,
    background = Blitbuffer.COLOR_WHITE,
    VerticalGroup:new{
      align = "left",
      title_bar,
      content,
    },
  }
  local movable = MovableContainer:new{ widget_frame }

  -- Build the dialog as an InputContainer with tap-outside-to-close
  local InputContainer = require("ui/widget/container/inputcontainer")
  local current_dialog = InputContainer:new{
    dimen = Geom:new{ x = 0, y = 0, w = screen_width, h = screen_height },
    CenterContainer:new{
      dimen = Geom:new{ w = screen_width, h = screen_height },
      movable,
    },
  }
  current_dialog._widget_frame = widget_frame
  current_dialog.ges_events = {
    TapClose = { GestureRange:new{
      ges = "tap",
      range = Geom:new{ w = screen_width, h = screen_height },
    }},
  }
  function current_dialog:onTapClose(arg, ges_ev)
    if ges_ev.pos:notIntersectWith(widget_frame.dimen) then
      UIManager:close(self)
    end
    return true
  end
  function current_dialog:onCloseWidget()
    UIManager:setDirty(nil, function()
      return "ui", widget_frame.dimen
    end)
  end
  function current_dialog:onShow()
    UIManager:setDirty(self, function()
      return "ui", widget_frame.dimen
    end)
    return true
  end
  return current_dialog
end

local function addLabel(vgroup, text, label_face)
  table.insert(vgroup, VerticalSpan:new{ width = Size.padding.large })
  table.insert(vgroup, TextWidget:new{
    text = text,
    face = label_face,
    bold = true,
    fgcolor = Blitbuffer.COLOR_DARK_GRAY,
  })
  table.insert(vgroup, VerticalSpan:new{ width = Size.padding.small })
end

local function appendScope(vgroup, plugin, state, options, selectScope,
                           content_width, radio_face, info_face, TextBoxWidget)
  local scope_table = RadioButtonTable:new{
    radio_buttons = {{
      { text = _("Full document"), provider = "full", checked = state.scope == "full" },
      {
        text = _("Pick section…"),
        provider = "section",
        checked = state.scope == "section",
        enabled = options.sections_enabled,
      },
    }},
    width = content_width,
    no_sep = true,
    sep_width = 0,
    face = radio_face,
    show_parent = plugin,
    parent = plugin,
    button_select_callback = selectScope,
  }
  table.insert(vgroup, scope_table)

  local detail
  if state.scope == "section" and state.section_label then
    detail = state.section_label
  elseif not options.sections_enabled then
    detail = _("Sections not available for this action.") .. "\n" .. _("Use KOReader's hidden flows to limit scope.")
  end
  if detail then
    table.insert(vgroup, VerticalSpan:new{ width = Size.padding.small })
    table.insert(vgroup, TextBoxWidget:new{
      text = detail,
      face = info_face,
      width = content_width,
      fgcolor = Blitbuffer.COLOR_DARK_GRAY,
    })
  end
end

-- Construct the widgets first. The controller owns the active dialog across rebuilds.
return function(plugin, action, action_name, state, options, summary, callbacks, previous)
  local screen_width = Screen:getWidth()
  local screen_height = Screen:getHeight()
  local dialog_width = math.floor(math.min(screen_width, screen_height) * 0.8)
  local content_width = dialog_width - 2 * Size.padding.large
  local label_face = Font:getFace("cfont", 18)
  local radio_face = Font:getFace("cfont", 20)
  local info_face = Font:getFace("cfont", 16)

  local TextBoxWidget = require("ui/widget/textboxwidget")
  local vgroup = VerticalGroup:new{ align = "left" }
  local popup_title = title(action_name, action, plugin)
  local title_bar = TitleBar:new{
    width = dialog_width,
    align = "left",
    with_bottom_line = true,
    title = popup_title,
    title_shrink_font_to_fit = true,
    close_callback = callbacks.close,
  }

  if options.show_scope then
    addLabel(vgroup, _("Scope"), label_face)
    appendScope(vgroup, plugin, state, options, callbacks.selectScope,
        content_width, radio_face, info_face, TextBoxWidget)
  end

  addLabel(vgroup, _("Source"), label_face)
  local source_table = RadioButtonTable:new{
    radio_buttons = sourceRows(state, action, options, summary),
    width = content_width,
    no_sep = true,
    face = radio_face,
    show_parent = plugin,
    parent = plugin,
    button_select_callback = callbacks.selectSource,
  }
  table.insert(vgroup, source_table)

  -- Action button (ButtonTable's zero_sep provides the separator line)
  table.insert(vgroup, VerticalSpan:new{ width = Size.padding.default })

  local action_buttons = ButtonTable:new{
    width = content_width,
    buttons = {{
      {
        text = _("Run"),
        callback = callbacks.run,
      },
    }},
    zero_sep = true,
    show_parent = previous,
  }
  table.insert(vgroup, CenterContainer:new{
    dimen = Geom:new{ w = content_width, h = action_buttons:getSize().h },
    action_buttons,
  })
  table.insert(vgroup, VerticalSpan:new{ width = Size.padding.default })
  return wrap(vgroup, title_bar, screen_width, screen_height)
end
