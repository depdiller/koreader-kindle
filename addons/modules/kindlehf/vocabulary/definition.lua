local BD = require("ui/bidi")
local Font = require("ui/font")
local Blitbuffer = require("ffi/blitbuffer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local _ = require("gettext")
local T = require("ffi/util").template

local subtitle_color = Blitbuffer.COLOR_GRAY_6
local list_info_face = Font:getFace("cfont", 14)

local function nonempty(value)
    return value and value ~= "" and value or nil
end

local function definitionSource(item)
    local provider
    if item.definition_kind == "dictionary" then
        provider = _("Dictionary")
    elseif item.definition_kind == "ai" then
        provider = _("Dict AI")
    elseif item.definition_kind == "translate" then
        provider = _("Translate")
    elseif item.definition_kind == "ai_translation" then
        provider = _("AI translation")
    elseif item.definition_kind == "koassistant" then
        provider = "KOAssistant"
    else
        return nil
    end
    local word = item.definition_word
    if word then
        word = word:gsub("%s+", " "):match("^%s*(.-)%s*$")
        if word == item.word:gsub("%s+", " ") then word = nil end
    end
    word = nonempty(word)
    if word then
        word = TextBoxWidget.PTF_BOLD_START .. BD.auto(word) .. TextBoxWidget.PTF_BOLD_END
    end
    local label = word and T(_("Definition source: %1 · %2"), provider, word)
        or T(_("Definition source: %1"), provider)
    return TextBoxWidget.PTF_HEADER .. label
end

local function definitionText(item, show_word, bold_word, source)
    local body = source and item.note:gsub("%s+$", "") or item.note
    local prefix = show_word and (item.word .. "\n\n") or ""
    local copy_end = source and #(prefix .. body) or nil
    if bold_word then
        prefix = TextBoxWidget.PTF_HEADER .. TextBoxWidget.PTF_BOLD_START .. item.word
            .. TextBoxWidget.PTF_BOLD_END .. "\n\n"
    end
    -- Reserve a final row in the same viewport and leave the source out of selectable text.
    if source then body = body .. "\n\u{00A0}" end
    return prefix .. body, copy_end
end

local function attachDefinitionSource(scroller, source)
    if not source then return end
    local textbox = scroller.text_widget
    local line_height = textbox:getLineHeight()
    local font_size = math.min(14, textbox:getFontSizeToFitHeight(line_height))
    local caption = TextBoxWidget:new{
        text = source, width = textbox.width, height = line_height,
        face = font_size == 14 and list_info_face or Font:getFace("cfont", font_size),
        fgcolor = subtitle_color, height_adjust = true,
        height_overflow_show_ellipsis = true, auto_para_direction = true,
    }
    textbox.definition_source = caption
    local paint = textbox.paintTo
    function textbox:paintTo(bb, x, y)
        paint(self, bb, x, y)
        local row = self:getAllLineCount() - self.virtual_line_num
        if row >= 0 and row < self:getVisLineCount() then
            local offset = math.floor((line_height - caption:getSize().h) / 2)
            caption:paintTo(bb, x, y + row * line_height + offset)
        end
    end
    local free = textbox.free
    function textbox:free(full)
        if full ~= false then caption:free(full) end
        free(self, full)
    end
end

local function definitionHeight(text, width, inset, face)
    local long = #text > 2048
    local measure = TextBoxWidget:new{
        text = long and "Ag" or text, face = face,
        auto_para_direction = true, for_measurement_only = true,
        width = width - 2 * inset - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
    }
    local line_height = measure:getLineHeight()
    local glyph_overflow = measure.line_glyph_extra_height
    local height = long and math.huge or measure:getAllLineCount() * line_height + 2 * inset
    measure:free()
    return height, 2 * line_height + 2 * inset, glyph_overflow
end

return {
    source = definitionSource,
    text = definitionText,
    attachSource = attachDefinitionSource,
    height = definitionHeight,
}
