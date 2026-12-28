local TextViewer = require("ui/widget/textviewer")
local TitleBar = require("ui/widget/titlebar")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ButtonTable = require("ui/widget/buttontable")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local Screen = require("device").screen
local Font = require("ui/font")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")

local TranslationView = TextViewer:extend{ note_editor_owner = true, frame_refresh_mode = "ui" }

function TranslationView.create(context, title, text, display_text)
    return TranslationView:new{
        title = title,
        title_multilines = true,
        text = text,
        display_text = display_text,
        text_type = "lookup",
        height = math.floor(Screen:getHeight() * 0.9),
        context = context,
        add_default_buttons = false,
    }
end

-- Menus and custom rows may retain a callback after their layout has been
-- replaced. The view and the original book range must still own the action.
function TranslationView:guardCallbacks(rows, slot)
    if not self.context.live_range then return end
    local token = {}
    self[slot] = token
    for _, row in ipairs(rows) do
        for _, item in ipairs(row) do
            for _, key in ipairs{ "callback", "hold_callback" } do
                local action = item[key]
                if action then
                    item[key] = function(...)
                        if self[slot] == token and self:currentSource() then return action(...) end
                    end
                end
            end
        end
    end
end

function TranslationView:onCloseWidget()
    self._selection_token = nil
    self:closeChild()
    self:releaseSource()
    return TextViewer.onCloseWidget(self)
end

function TranslationView:refreshVocabularyAction()
    local notes = package.loaded.vocab_notes
    local saved = notes and self.context.word and notes.hasWord(self.context.word)
    if saved == nil then return end
    self.vocabulary_saved = saved
end

function TranslationView:closeChild()
    Windows.close(self.child)
end

function TranslationView:showChild(child)
    Windows.show(self, child, "child")
end

function TranslationView:clearTranslationSelection()
    if not self.selected_translation then return end
    self.selected_translation = nil
    local text_widget = self.scroll_text_w.text_widget
    if text_widget:clearHighlight() then text_widget:redrawHighlight() end
    self:updateDock()
end

function TranslationView:handleTextSelection(text)
    self.selected_translation = text
    self:updateDock()
end

function TranslationView:handleEvent(event)
    local gesture = event.handler == "onGesture" and event.args[1]
    local preview = self.original_preview and self.original_preview.dimen
    -- The title controls' padded hit targets reach into the source panel.
    if not UIManager._input_gestures_disabled and self.original_truncated and preview
            and gesture and gesture.ges == "tap"
            and gesture.pos:intersectWith(preview) then
        self:showOriginal()
        return true
    end
    return TextViewer.handleEvent(self, event)
end

function TranslationView:onTapClose(arg, gesture)
    if self.selected_translation and gesture.pos:intersectWith(self.textw.dimen) then
        self:clearTranslationSelection()
        return true
    end
    return TextViewer.onTapClose(self, arg, gesture)
end

function TranslationView:fitHeight(text, maximum)
    if #text > 2048 then return maximum end
    local text_types = G_reader_settings:readSetting("textviewer_text_types")
    local settings = text_types and text_types[self.text_type] or self.text_types[self.text_type]
    local font_size = self.text_font_size or settings.font_size
    local monospace = self.monospace_font
    if monospace == nil then monospace = settings.monospace_font end
    local face = Font:getFace(monospace and "smallinfont" or "x_smallinfofont", font_size)
    local padding = 2 * (self.text_padding + self.text_margin)
    local measure = TextBoxWidget:new{
        text = text,
        face = face,
        width = self.width - padding - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
        auto_para_direction = self.auto_para_direction,
        para_direction_rtl = self.para_direction_rtl,
        for_measurement_only = true,
    }
    local text_height = measure:getAllLineCount() * measure:getLineHeight()
    measure:free()
    local title = TitleBar:new{
        width = self.width, align = "left", with_bottom_line = true,
        title = self.title, title_multilines = self.title_multilines,
        left_icon = self.show_menu and "appbar.menu",
        close_callback = function() end,
    }
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = self.buttons_table, zero_sep = true,
    }
    local height = text_height + padding + title:getHeight() + dock:getSize().h
    title:free()
    dock:free()
    return math.min(maximum, height)
end

local function bindSelection(self)
    local scroll_callback = self.scroll_text_w.scroll_callback
    self.scroll_text_w.scroll_callback = function(low, high)
        scroll_callback(low, high)
        self:clearTranslationSelection()
    end

    local hold_start = self.ges_events and self.ges_events.HoldStartText
    if hold_start then
        local rate = G_reader_settings:readSetting("hold_pan_rate") or (Screen.low_pan_rate and 5.0 or 30.0)
        self.ges_events.HoldPanText = { GestureRange:new{
            ges = "hold_pan", range = hold_start[1].range, rate = rate,
        } }
        self.scroll_text_w.text_widget.highlight_text_selection = true
    end
end

function TranslationView:init(reinit)
    self._menu_token = nil
    -- Font and height changes invalidate selection geometry, including when
    -- the panel controller rebuilds the view directly.
    if reinit then self.selected_translation = nil end
    if not reinit and self.context.word then
        self:refreshVocabularyAction()
    end
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local full_height = self.height
    local original = self:makeOriginalPreview(full_height)
    self.original_preview = original
    if reinit and self.frame then self.frame:free() end
    self.buttons_table = self:makeDockRows()
    local text = self.text
    self.text = self.display_text or text
    self.height = self:fitHeight(self.text, full_height - original:getSize().h)
    TextViewer.init(self, reinit)
    Layout.fitTitleMenuTarget(self.titlebar)
    self.text = text
    self.height = full_height
    local contents = self.frame[1]
    table.insert(contents, 2, original)
    contents:resetLayout()
    bindSelection(self)
end

function TranslationView:reinit()
    self:closeChild()
    return TextViewer.reinit(self)
end

return TranslationView
