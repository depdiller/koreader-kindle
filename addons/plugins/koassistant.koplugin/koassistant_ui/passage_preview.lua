local Font = require("ui/font")
local TextBoxWidget = require("ui/widget/textboxwidget")
local util = require("util")
local ActionGrid = require("koassistant_ui.action_grid")
local _ = require("koassistant_gettext")
local Size = require("ui/size")
local Button = require("ui/widget/button")
local Blitbuffer = require("ffi/blitbuffer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local VerticalGroup = require("ui/widget/verticalgroup")
local FrameContainer = require("ui/widget/container/framecontainer")

local Request = require("koassistant_request")

local function newPassagePreview(quote, text, width)
  if quote then return quote.preview(text, width, 2) end
  local face = Font:getFace("smallinfofont")
  return TextBoxWidget:new{
    text = text,
    face = face,
    width = width,
    height = 2 * math.floor(1.3 * face.size + 0.5),
    height_adjust = true,
    height_overflow_show_ellipsis = true,
    auto_para_direction = true,
  }
end

local function getPassagePreview(quote, selection, nearby, width, button_space, markPassage)
  local before, after = Request.splitNearbySelection(selection, nearby)
  local text = util.trim((before and before .. markPassage(selection) .. after or selection):gsub("%s+", " "))
  -- Older requests can carry a separate excerpt without selection markers.
  local attached = not before and Request.hasNearbyText(selection, nearby, util.trim)
  local preview = newPassagePreview(quote, text, attached and width - button_space or width)
  if not preview.line_with_ellipsis then return preview, attached end

  preview:free()
  if before then
    -- Keep the selection on screen even when the saved prefix spans many lines.
    local chars = util.splitToChars(before:gsub("%s+", " "))
    before = table.concat(chars, "", math.max(1, #chars - 31))
    if #chars > 32 then before = before:gsub("^%S+%s+", "", 1) end
    text = util.trim((before .. markPassage(selection) .. after):gsub("%s+", " "))
  end
  return newPassagePreview(quote, text, width - button_space), true
end

return function(self, body, textw_height, explain, features, markPassage)
  self._passage_button = nil
  if not explain and not self._show_sent_book_text and features and features._assistant_passage_preview and self.original_highlighted_text
      and self.original_highlighted_text ~= "" then
    local quote = package.loaded.kindle_quote_style
    local selection = self.original_highlighted_text
    local nearby = features._compose_nearby_text or features._original_context
    local has_nearby = Request.hasNearbyText(selection, nearby, util.trim)
    local tap_size = ActionGrid.target()
    local label = has_nearby and _("Nearby text…") or _("Read passage…")
    local font_size = 16
    local gap = Size.padding.small
    local width = self.width - 2 * self.text_padding
    local button_width = ActionGrid.labelWidth(label, true, nil, font_size)
    local beside = button_width + gap <= width / 2
    local preview, has_more = getPassagePreview(quote, selection, nearby, width,
      beside and button_width + gap or 0, markPassage)
    local preview_group = preview
    if has_more then
      self._passage_button = Button:new{
        text = label,
        width = beside and button_width or width,
        height = tap_size,
        padding = 0,
        bordersize = 0,
        background = quote and quote.background or Blitbuffer.COLOR_WHITE,
        text_font_size = font_size,
        text_font_bold = true,
        callback = function() self:showPassageContext() end,
      }
      if beside then
        preview_group = HorizontalGroup:new{
          align = "center", preview, HorizontalSpan:new{ width = gap }, self._passage_button,
        }
      else
        preview_group = VerticalGroup:new{ preview, self._passage_button }
      end
      if self.button_table.layout then
        -- The quote is above the toolbar. Preserve the current toolbar focus.
        table.insert(self.button_table.layout, 1, { self._passage_button })
        self.button_table.selected.y = self.button_table.selected.y + 1
      end
    end
    local inset = quote and quote.panel(preview_group, self.text_padding) or FrameContainer:new{
      bordersize = 0, padding = self.text_padding, preview_group,
    }
    body[#body + 1] = inset
    textw_height = textw_height - inset:getSize().h
  end
  return textw_height
end
