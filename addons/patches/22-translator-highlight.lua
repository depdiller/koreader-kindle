local logger = require("logger")
logger.info("Applying translator highlight patch")

local Translator = require("ui/translator")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local GestureRange = require("ui/gesturerange")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local saveVocabularySelection = package.loaded.vocab_selection
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local util = require("util")
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

local main_thread = {}
local translations = setmetatable({}, { __mode = "k" })

local function getSourceReader(context)
    local reader = context.reader
    if reader and require("apps/reader/readerui").instance == reader and reader.document == context.document then
        return reader
    end
end

local function getSourceHighlight(context, reader)
    local highlight = reader and reader.highlight
    local selection = context.selection
    if highlight and selection and highlight.selected_text == selection then
        return highlight
    end
end

local function showSelectionPopup(tv, context, text, hold_pos)
    local text_widget = tv.scroll_text_w.text_widget

    local function clearHighlight()
        if text_widget:clearHighlight() then
            text_widget:redrawHighlight()
        end
    end

    local reader = getSourceReader(context)
    local highlight = getSourceHighlight(context, reader)
    local popup
    local function closePopup()
        UIManager:close(popup)
        clearHighlight()
    end
    local actions = {
        {
            icon = "hl.add-note",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = highlight ~= nil and (context.annotation_index ~= nil or highlight.saveHighlightFormatted ~= nil),
            callback = function()
                closePopup()
                local source_reader = getSourceReader(context)
                local highlight = getSourceHighlight(context, source_reader)
                if not highlight then return end
                local index = context.annotation_index
                if index then
                    if context.annotation and source_reader.annotation.annotations[index] == context.annotation then
                        highlight:editNote(index, false, text)
                    end
                elseif highlight.saveHighlightFormatted then
                    index = highlight:saveHighlightFormatted(true, "none", nil)
                    if index then
                        highlight:editNote(index, true, text)
                    end
                end
            end,
        },
        {
            icon = "hl.copy",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = Device:hasClipboard(),
            callback = function()
                closePopup()
                Device.input.setClipboardText(text)
                UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
            end,
        },
        {
            icon = "hl.dict",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = reader ~= nil,
            callback = function()
                closePopup()
                local source_reader = getSourceReader(context)
                if source_reader then
                    source_reader:handleEvent(Event:new("LookupWord", text))
                end
            end,
        },
        {
            icon = "hl.vocab",
            icon_width = ICON_SIZE,
            icon_height = ICON_SIZE,
            enabled = context.source_word ~= nil,
            callback = function()
                closePopup()
                local source_reader = getSourceReader(context)
                local source_highlight = getSourceHighlight(context, source_reader)
                local selection = source_highlight and context.selection
                local skip_note = context.annotation_index ~= nil or (source_highlight and not source_highlight.saveHighlightFormatted)
                saveVocabularySelection(context.source_word, text, source_reader, selection, skip_note)
            end,
        },
    }
    local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
    local inset = 2 * (Size.border.window + Size.padding.button)
    local separator = Size.line.medium
    local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
    local columns = math.max(1, math.min(#actions, math.floor((screen_w - inset + separator) / (target + separator))))
    local width = math.min(screen_w, math.max(math.floor(math.min(screen_w, screen_h) * 0.4),
        columns * target + (columns - 1) * separator + inset))
    local rows = {}
    for i, action in ipairs(actions) do
        action.height = math.max(ICON_SIZE, target - 2 * Size.padding.buttontable)
        local row = math.ceil(i / columns)
        rows[row] = rows[row] or {}
        table.insert(rows[row], action)
    end

    local top, bottom
    for _, rect in ipairs(text_widget and text_widget.highlight_rects or {}) do
        local y = text_widget.dimen.y + rect.y
        top = math.min(top or y, y)
        bottom = math.max(bottom or y + rect.h, y + rect.h)
    end
    local gap = Size.margin.small
    local anchor_top = math.max(0, (top or hold_pos.y) - gap)
    local anchor_bottom = math.min(screen_h, (bottom or hold_pos.y) + gap)

    popup = ButtonDialog:new{
        width = width,
        buttons = rows,
        anchor = function()
            local content = popup:getContentSize()
            local x = math.floor(hold_pos.x - content.w / 2)
            local frame = tv.movable.dimen
            if content.w + 2 * gap <= frame.w then
                x = math.max(frame.x + gap, math.min(x, frame.x + frame.w - gap - content.w))
            end
            return { x = x, y = anchor_top, w = content.w, h = anchor_bottom - anchor_top }
        end,
        tap_close_callback = clearHighlight,
        onCloseWidget = function(closing)
            tv._translation_popup = nil
            return ButtonDialog.onCloseWidget(closing)
        end,
    }
    tv._translation_popup = popup
    UIManager:show(popup)
end

local orig_tv_close = TextViewer.onCloseWidget
function TextViewer:onCloseWidget()
    if self._translation_popup then UIManager:close(self._translation_popup) end
    return orig_tv_close(self)
end

local orig_tv_init = TextViewer.init
function TextViewer:init(reinit)
    if reinit and self._translation_popup then UIManager:close(self._translation_popup) end
    orig_tv_init(self, reinit)

    -- The pinned Translator creates a TextViewer with text_type "lookup".
    if not reinit and self.text_type == "lookup" then
        self._translation_context = translations[coroutine.running() or main_thread]
    end
    local context = self._translation_context
    if not context then return end

    local hold_start = self.ges_events and self.ges_events.HoldStartText
    local hold_release = self.ges_events and self.ges_events.HoldReleaseText
    local text_widget = self.scroll_text_w and self.scroll_text_w.text_widget
    if not hold_start or not hold_release or not text_widget then return end

    local hold_pan_rate = G_reader_settings:readSetting("hold_pan_rate") or (Screen.low_pan_rate and 5.0 or 30.0)
    self.ges_events.HoldPanText = {
        GestureRange:new{
            ges = "hold_pan",
            range = hold_start[1].range,
            rate = hold_pan_rate,
        },
    }
    text_widget.highlight_text_selection = true
    local orig_onHoldRelease = text_widget.onHoldReleaseText
    text_widget.onHoldReleaseText = function(widget, callback, gesture)
        if callback == hold_release.args and gesture and gesture.pos then
            return orig_onHoldRelease(widget, function(text)
                showSelectionPopup(self, context, text, gesture.pos)
            end, gesture)
        end
        return orig_onHoldRelease(widget, callback, gesture)
    end
end

local orig_showTranslation = Translator._showTranslation
function Translator:_showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    local reader = require("apps/reader/readerui").instance
    local document = reader and reader.document
    local highlight = from_highlight and document and reader.highlight
    local selection = highlight and highlight.selected_text
    if selection and not (selection.pos0 and selection.pos1) then
        selection = nil
    end
    local source_word = (detailed_view or from_highlight) and util.cleanupSelectedText(text)
    local thread = coroutine.running() or main_thread
    local previous = translations[thread]
    translations[thread] = {
        source_word = source_word ~= "" and source_word or nil,
        reader = reader,
        document = document,
        selection = selection,
        annotation_index = index,
        annotation = index and reader and reader.annotation.annotations[index],
    }

    -- The request can yield while Trapper waits for the translation service.
    local ok, result = xpcall(orig_showTranslation, debug.traceback, self,
        text, detailed_view, source_lang, target_lang, from_highlight, index)
    translations[thread] = previous
    if not ok then error(result, 0) end
    return result
end

logger.info("Translator highlight patch applied successfully")
