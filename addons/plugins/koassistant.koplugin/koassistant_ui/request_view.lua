local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local Device = require("device")
local _ = require("koassistant_gettext")
local Notification = require("ui/widget/notification")
local ScrollHtmlWidget = require("ui/widget/scrollhtmlwidget")
local Screen = Device.screen
local ActionGrid = require("koassistant_ui.action_grid")
local Size = require("ui/size")
local RequestScroll = require("koassistant_ui.request_scroll")

local function clearTextHighlight(viewer)
  local scroll = viewer.scroll_text_w
  local inner = scroll and (scroll.htmlbox_widget or scroll.text_widget)
  if inner and inner.clearHighlight and inner:clearHighlight() then
    inner:redrawHighlight()
  end
end

local RequestOptionsView = TextViewer:extend{}

function RequestOptionsView:onShow()
  UIManager:setDirty(self, function() return "ui", self.frame.dimen end)
  return true
end

function RequestOptionsView:onCloseWidget()
  UIManager:setDirty(nil, function()
    if self.frame.dimen then return "ui", self.frame.dimen end
  end)
end

function RequestOptionsView:handleTextSelection(text)
  clearTextHighlight(self)
  if Device:hasClipboard() then
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
  end
end

function RequestOptionsView:init(reinit)
  -- Reuse the native title, controls and dismissal. Paginate the styled sections
  -- together so long quotations can be read with one scrollbar.
  local text = self.text
  self.text = ""
  TextViewer.init(self, reinit)
  self.key_events.ShowMenu = nil
  self.text = text
  local plain = self.scroll_text_w
  local css = [[
@page { margin: 0; font-family: 'Noto Sans'; }
body { margin: 0; line-height: 1.3; }
h2 { font-size: 1em; font-weight: bold; margin: 0 0 0.3em; page-break-after: avoid; }
p { margin: 0; }
.request-section { margin: 0 0 0.85em; }
.request-quote { background-color: #eee; color: #333; padding: 0.35em 0.55em; }
]]
  local function createScroll(height)
    return ScrollHtmlWidget:new{
      html_body = self.request_html,
      css = css,
      default_font_size = Screen:scaleBySize(self.text_font_size),
      width = plain.width,
      height = height,
      dialog = self,
      highlight_text_selection = true,
    }
  end
  local scroll = createScroll(plain.height)
  if self.fit_passage then
    local used_height = scroll:getSinglePageHeight()
    if used_height then
      local fit_height = math.max(ActionGrid.target(), used_height + Size.padding.default)
      if fit_height < plain.height then
        scroll:free()
        scroll = createScroll(fit_height)
      end
    end
  end
  plain:free()
  -- The native viewer queued a refresh for the temporary text widget. Its
  -- geometry will be read after painting, so use the rendered widget's region.
  plain.dimen = scroll.dimen
  self.scroll_text_w = scroll
  self.textw[1] = scroll
  local quote = package.loaded.kindle_quote_style
  if quote and quote.enablePan then
    RequestScroll.enable(scroll, self.textw, quote)
    if self.ges_events.HoldPanText then
      self.ges_events.HoldPanText[1].ges = "hold_pan"
    end
  end
  self.frame[1][2].dimen.h = self.textw:getSize().h
  self.frame[1]:resetLayout()
end


return { View = RequestOptionsView, clearHighlight = clearTextHighlight }
