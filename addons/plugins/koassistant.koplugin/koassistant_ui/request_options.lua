local UIManager = require("ui/uimanager")
local _ = require("koassistant_gettext")
local ActionGrid = require("koassistant_ui.action_grid")
local TextViewer = require("ui/widget/textviewer")
local UIConstants = require("koassistant_ui.constants")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local Geom = require("ui/geometry")

local Overlay = require("koassistant_ui.composer_overlay")
local Content = require("koassistant_ui.request_content")
local RequestOptionsView = require("koassistant_ui.request_view").View

local function bounds(options)
  local height = options.compact and UIConstants.COMPACT_DIALOG_HEIGHT() or UIConstants.CHAT_HEIGHT()
  local width = options.compact and math.floor(Screen:getWidth() * 0.82) or UIConstants.CHAT_WIDTH()
  local anchor
  if options.sent_sources and options.owner then
    local owner = options.owner
    local header_height = owner._titlebar:getHeight()
    local frame_height = owner.frame:getSize().h
    local gap = Size.margin.default
    local header = owner._titlebar.dimen
    local screen_height = Screen:getHeight()
    local header_y = header and header.y or math.floor((screen_height - frame_height) / 2)
    local above = header_y - gap
    local below = screen_height - header_y - header_height - gap
    local body = frame_height - header_height - owner.button_table:getSize().h - 3 * gap
    local available = math.min(body, below)
    local pop_down = true
    if available < 3 * ActionGrid.buttonHeight() then
      -- A short answer can contain a long source. Use the larger space
      -- around its title when the source needs to extend outside the answer.
      pop_down = below >= above
      available = math.max(above, below)
    end
    height = math.min(height, available)
    anchor = function()
      local painted_header = owner._titlebar.dimen
      return Geom:new{
        x = math.floor((Screen:getWidth() - width) / 2),
        y = painted_header.y - gap,
        w = width,
        h = painted_header.h + 2 * gap,
      }, pop_down
    end
  end
  return width, height, anchor
end

local function choices(state, options, has_nearby)
  local rows = {}
  if options.regenerate then
    rows[1] = {}
    for _, choice in ipairs({
      { id = "selection_only", text = _("Without nearby text"), nearby = false },
      { id = "with_nearby", text = _("With nearby text"), nearby = true },
    }) do
      rows[1][#rows[1] + 1] = {
        text = choice.text,
        id = choice.id,
        height = ActionGrid.buttonHeight(),
        font_bold = false,
        callback = function()
          state.viewer:onClose()
          options.regenerate(choice.nearby)
        end,
      }
    end
  elseif has_nearby and options.apply then
    local function nearbyLabel()
      return state.included and _("Nearby text: included") or _("Nearby text: excluded")
    end
    rows[1] = {{
      text = nearbyLabel(),
      id = "nearby_text",
      height = ActionGrid.buttonHeight(),
      callback = function()
        state.included = not state.included
        local button = state.viewer.button_table:getButtonById("nearby_text")
        button:setText(nearbyLabel(), button.width)
        UIManager:setDirty(state.viewer, "ui", button.dimen)
      end,
    }}
    rows[2] = {{
      text = _("Cancel"),
      id = "close",
      height = ActionGrid.buttonHeight(),
      callback = function() state.viewer:onClose() end,
    }, {
      text = _("Apply"),
      id = "apply",
      height = ActionGrid.buttonHeight(),
      callback = function()
        options.apply(state.included, state.composer)
        state.viewer:onClose()
      end,
    }}
  else
    rows[1] = {{
      text = _("Close"),
      id = "close",
      height = ActionGrid.buttonHeight(),
      callback = function() state.viewer:onClose() end,
    }}
  end
  return rows
end

return function(ChatGPTViewer, markPassage, addHtmlBidiAttributes)
  function ChatGPTViewer.showRequestOptions(selection, nearby, included, options)
    local composer = options.composer
    local keyboard_visible = composer and composer:isKeyboardVisible()
    if keyboard_visible then composer:onCloseKeyboard() end
    local sections, html, has_nearby = Content(selection, nearby, options, markPassage)
    local state = { composer = composer, included = included }
    local rows = choices(state, options, has_nearby)
    local viewer_type = #html > 0 and RequestOptionsView or TextViewer
    local width, height, anchor = bounds(options)
    local viewer = viewer_type:new{
      title = options.sent_sources and _("Book text sent")
        or options.regenerate and _("Regenerate")
        or options.compact and (has_nearby and _("Nearby text") or _("Selected passage"))
        or _("Request options"),
      show_menu = false,
      text = table.concat(sections, "\n\n"),
      request_html = addHtmlBidiAttributes(table.concat(html), { use_starts_with_rtl = true }),
      fit_passage = options.compact,
      width = width,
      anchor = anchor,
      height = height,
      buttons_table = rows,
    }
    state.viewer = viewer
    if options.owner then
      Overlay.capture(viewer, function(new_owner) return options.reopen(new_owner, state.included) end)
      options.owner:showOwnedMenu(viewer)
    else
      if options.reopen then Overlay.capture(viewer, options.reopen) end
      Overlay.attach(viewer, composer, keyboard_visible, function(new_composer)
        return ChatGPTViewer.showRequestOptions(selection, nearby, state.included, {
          apply = options.apply, composer = new_composer, book = options.book,
        })
      end)
      UIManager:show(viewer)
    end
    return viewer
  end
end
