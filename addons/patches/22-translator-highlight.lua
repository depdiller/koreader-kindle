local logger = require("logger")
logger.info("Applying translator highlight patch")

local Translator = require("ui/translator")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local GestureRange = require("ui/gesturerange")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local Device = require("device")
local Screen = Device.screen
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

local function saveVocabulary(context, text)
    local VocabNotes = package.loaded["vocab_notes"]
    if not VocabNotes then
        UIManager:show(Notification:new{ text = _("Vocabulary notes not available.") })
        return
    end

    local reader = getSourceReader(context)
    local highlight = getSourceHighlight(context, reader)
    local prev_context, next_context, selection_text
    if highlight then
        prev_context, next_context = highlight:getSelectedWordContext(15)
        selection_text = util.cleanupSelectedText(context.selection.text or "")
        if selection_text == "" or selection_text == context.source_word then
            selection_text = nil
        end
    end
    local saved, err = VocabNotes.saveDefinition{
        word = context.source_word,
        book_title = VocabNotes.getBookTitle(reader),
        time = os.time(),
        note = text,
        prev_context = prev_context,
        next_context = next_context,
        highlight = selection_text,
    }
    if not saved then
        error(err or "could not save vocabulary definition", 0)
    end

    if highlight and not context.annotation_index then
        local ok, note_err = pcall(function()
            local index = highlight:saveHighlightFormatted(true, "none", nil)
            local annotation = index and reader.annotation.annotations[index]
            if not annotation then error("could not save book note", 0) end
            annotation.note = text
            reader:handleEvent(Event:new("AnnotationsModified",
                { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
        end)
        if not ok then
            logger.warn("Translation vocabulary saved, book note failed:", note_err)
            UIManager:show(Notification:new{ text = _("Saved to vocabulary builder, but the book note could not be saved.") })
            return
        end
    end
    UIManager:show(Notification:new{ text = _("Saved to vocabulary builder.") })
end

local function showSelectionPopup(tv, context, text, hold_pos)
    local text_widget = tv.scroll_text_w.text_widget
    local line_h = text_widget.line_height_px or Screen:scaleBySize(30)
    local zone_h = math.floor(line_h * 1.5)
    local zone_y = hold_pos.y - math.floor(zone_h / 2)

    local function clearHighlight()
        if text_widget:clearHighlight() then
            text_widget:redrawHighlight()
        end
    end

    local reader = getSourceReader(context)
    local popup
    local function closePopup()
        UIManager:close(popup)
        clearHighlight()
    end
    popup = ButtonDialog:new{
        width_factor = 0.4,
        buttons = {
            {
                {
                    icon = "hl.add-note",
                    icon_width = ICON_SIZE,
                    icon_height = ICON_SIZE,
                    enabled = getSourceHighlight(context, reader) ~= nil,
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
                        else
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
                        local ok, err = pcall(saveVocabulary, context, text)
                        if not ok then
                            logger.warn("Vocab add error:", err)
                            UIManager:show(Notification:new{ text = _("Error adding to vocabulary.") })
                        end
                    end,
                },
            },
        },
        anchor = function()
            local content = popup:getContentSize()
            if not content then return { x = hold_pos.x, y = zone_y, h = zone_h, w = 0 } end
            local anchor_x = hold_pos.x - math.floor(content.w / 2)
            anchor_x = math.max(0, math.min(anchor_x, Screen:getWidth() - content.w))
            return { x = anchor_x, y = zone_y, h = zone_h, w = 0 }
        end,
        tap_close_callback = clearHighlight,
    }
    UIManager:show(popup)
end

local orig_tv_init = TextViewer.init
function TextViewer:init(reinit)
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
