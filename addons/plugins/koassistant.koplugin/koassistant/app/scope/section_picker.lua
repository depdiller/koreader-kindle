local _ = require("koassistant_gettext")
local T = require("ffi/util").template
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local InfoMessage = require("ui/widget/infomessage")
local Chapters = require("koassistant.app.scope.chapters")
local Pages = require("koassistant.app.scope.document_pages")
local attachTree = require("koassistant.app.scope.toc_tree")

local function rows(self, entries, toc_indent)
  -- Find current reading page for auto-expand
  local current_page = self.ui.view and self.ui.view.state
      and self.ui.view.state.page or 0

  -- Build full TOC array with indent, depth, page range fields
  local full_toc = {}
  for i, entry in ipairs(entries) do
    local d = entry.depth or 1
    local title = entry.title
    -- Use visible page numbers for display
    local vis_sp = self.ui.document.getPageNumberInFlow
        and self.ui.document:getPageNumberInFlow(entry.start_page) or entry.start_page
    local vis_ep = self.ui.document.getPageNumberInFlow
        and self.ui.document:getPageNumberInFlow(entry.end_page) or entry.end_page
    if not title or title == "" then title = T(_("Page %1"), vis_sp) end
    local is_current = current_page >= entry.start_page and current_page <= entry.end_page
    table.insert(full_toc, {
      text = title,
      mandatory = T(_("pp %1–%2"), vis_sp, vis_ep),
      indent = toc_indent * (d - 1),
      depth = d,
      index = i,
      start_page = entry.start_page,
      end_page = entry.end_page,
      is_current = is_current,
      _entry = entry,
    })
  end
  return full_toc
end

local function bindSelection(toc_menu, menu_container, self_ref, opts, action, BD)
  -- Override onMenuSelect: left-zone tap toggles expand/collapse, rest selects entry
  function toc_menu:onMenuSelect(item, pos)
    if item.state and pos and pos.x then
      local do_toggle = BD.mirroredUILayout() and pos.x > 0.7 or pos.x < 0.3
      if do_toggle then
        item.state.callback(item.index)
        return true
      end
    end
    local entry = item._entry
    if not entry then return true end
    UIManager:close(menu_container)
    if opts and opts.on_select then
      opts.on_select(entry)
    else
      self_ref:_showSectionXrayNameInput(action, entry)
    end
    return true
  end

  -- Long-press: show full title (same as KOReader TOC)
  function toc_menu:onMenuHold(item)
    if not Device:isTouchDevice() and item.state then
      item.state.callback(item.index)
    else
      UIManager:show(InfoMessage:new{
        show_icon = false,
        text = item.text or "",
      })
    end
    return true
  end

  toc_menu.close_callback = function()
    UIManager:close(menu_container)
  end
  toc_menu.show_parent = menu_container
end

local function toggleButton(Button, parent, icon, size, angle)
  return Button:new{
    icon = icon,
    icon_rotation_angle = angle,
    width = size * 2,
    icon_width = size,
    icon_height = size,
    bordersize = 0,
    show_parent = parent,
    callback = function() end,
    onTapSelectButton = function() end,
  }
end

--- Show TOC picker for section selection.
--- @param action table Action definition (used by X-Ray legacy path)
--- @param opts table|nil { title = string, on_select = function(entry) }
---   When on_select is provided, it's called with the TOC entry instead of the X-Ray name input flow.
return function(self, action, opts)
  if not self.ui or not self.ui.document or not self.ui.toc then return end

  local toc = self.ui.toc.toc
  if not toc or #toc == 0 then
    UIManager:show(InfoMessage:new{ text = _("This book has no table of contents."), timeout = 3 })
    return
  end

  local raw_total_pages = self.ui.document.info.number_of_pages or 0
  local BD = require("ui/bidi")
  local Blitbuffer = require("ffi/blitbuffer")
  local Button = require("ui/widget/button")
  local CenterContainer = require("ui/widget/container/centercontainer")
  local Font = require("ui/font")
  require("ui/geometry")
  local Menu = require("ui/widget/menu")
  local Size = require("ui/size")
  local TextWidget = require("ui/widget/textwidget")

  local effective_toc, total_pages = Pages.visibleToc(self.ui.document, toc, raw_total_pages)
  if #effective_toc == 0 then
    UIManager:show(InfoMessage:new{ text = _("No chapters available."), timeout = 3 })
    return
  end
  local entries, max_depth = Chapters.entries(effective_toc, total_pages)
  -- Calculate indentation unit: width of 4 spaces (same as KOReader TOC)
  local items_font_size = 18
  local tmp = TextWidget:new{
    text = "    ",
    face = Font:getFace("smallinfofont", items_font_size),
  }
  local toc_indent = tmp:getSize().w
  tmp:free()
  local full_toc = rows(self, entries, toc_indent)
  -- Expand/collapse button sizing (same calculation as KOReader TOC)
  local items_per_page = 14
  local icon_size = math.floor(Screen:getHeight() / items_per_page * 2 / 5)
  local button_width = icon_size * 2
  local can_collapse = max_depth > 1

  -- Create the TOC menu (full-screen widget)
  local picker_title = (opts and opts.title) or _("Select Section")
  local toc_menu = Menu:new{
    title = picker_title,
    state_w = can_collapse and button_width or 0,
    is_borderless = true,
    is_popout = false,
    single_line = true,
    align_baselines = true,
    with_dots = true,
    items_per_page = items_per_page,
    items_font_size = items_font_size,
    items_mandatory_font_size = items_font_size - 4,
    items_padding = can_collapse and math.floor(Size.padding.fullscreen / 2) or nil,
    line_color = Blitbuffer.COLOR_WHITE,
  }

  local menu_container = CenterContainer:new{
    dimen = Screen:getSize(),
    covers_fullscreen = true,
    toc_menu,
  }

  -- Create expand/collapse buttons (after menu, for show_parent)
  local expand_button = toggleButton(Button, menu_container, "control.expand", icon_size,
      BD.mirroredUILayout() and 180 or 0)
  local collapse_button = toggleButton(Button, menu_container, "control.collapse", icon_size)
  local collapsed_toc = attachTree(toc_menu, full_toc, can_collapse, expand_button, collapse_button)
  bindSelection(toc_menu, menu_container, self, opts, action, BD)
  toc_menu:switchItemTable(nil, collapsed_toc, collapsed_toc.current or -1)
  UIManager:show(menu_container)
end
