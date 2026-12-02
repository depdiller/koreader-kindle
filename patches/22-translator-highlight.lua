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
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

local hold_pan_rate = G_reader_settings:readSetting("hold_pan_rate")
if not hold_pan_rate then
    hold_pan_rate = Screen.low_pan_rate and 5.0 or 30.0
end

local function setupTranslatorWidgets(tv)
    local tw = tv.scroll_text_w and tv.scroll_text_w.text_widget
    if not tw then return end

    tw.highlight_text_selection = true

    local orig_onHoldRelease = tw.onHoldReleaseText
    tw.onHoldReleaseText = function(tw_self, callback, ges)
        if ges and ges.pos then
            tv._last_hold_pos = { x = ges.pos.x, y = ges.pos.y }
        end
        return orig_onHoldRelease(tw_self, callback, ges)
    end

    tv.handleTextSelection = function(tv_self, text, hold_duration, start_idx, end_idx, to_source_index_func)
        local hold_pos = tv._last_hold_pos
        if not hold_pos then
            if Device:hasClipboard() then
                Device.input.setClipboardText(text)
                UIManager:show(Notification:new{
                    text = _("Copied to clipboard."),
                })
            end
            return
        end

        local cur_tw = tv.scroll_text_w and tv.scroll_text_w.text_widget
        local line_h = cur_tw and cur_tw.line_height_px or Screen:scaleBySize(30)
        local zone_h = math.floor(line_h * 1.5)
        local zone_y = hold_pos.y - math.floor(zone_h / 2)

        local function clearHighlight()
            if cur_tw and cur_tw:clearHighlight() then
                cur_tw:redrawHighlight()
            end
        end

        local popup
        popup = ButtonDialog:new{
            width_factor = 0.4,
            buttons = {
                {
                    {
                        icon = "hl.add-note",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            UIManager:close(popup)
                            clearHighlight()
                            local ui = require("apps/reader/readerui").instance
                            if ui and ui.highlight then
                                local index = ui.highlight:saveHighlightFormatted(true, "none", nil)
                                if index then
                                    ui.highlight:editNote(index, true, text)
                                end
                            end
                        end,
                    },
                    {
                        icon = "hl.copy",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            UIManager:close(popup)
                            Device.input.setClipboardText(text)
                            clearHighlight()
                            UIManager:show(Notification:new{
                                text = _("Copied to clipboard."),
                            })
                        end,
                    },
                    {
                        icon = "hl.dict",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            local ui = require("apps/reader/readerui").instance
                            if ui then
                                ui:handleEvent(Event:new("LookupWord", text))
                            end
                        end,
                    },
                    {
                        icon = "hl.vocab",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            UIManager:close(popup)
                            clearHighlight()
                            local ok, err = pcall(function()
                                local source_word = tv._source_word
                                if not source_word or source_word == "" then
                                    source_word = text
                                end
                                if not source_word or source_word == "" then
                                    UIManager:show(Notification:new{ text = _("No word to add.") })
                                    return
                                end
                                local ui = require("apps/reader/readerui").instance
                                local prev_context, next_context, highlight
                                if ui and ui.highlight then
                                    if ui.highlight.selected_text then
                                        local sel = ui.highlight.selected_text
                                        if sel.text then
                                            local util = require("util")
                                            highlight = util.cleanupSelectedText(sel.text)
                                            if highlight == source_word then highlight = nil end
                                        end
                                        pcall(function()
                                            prev_context, next_context = ui.highlight:getSelectedWordContext(15)
                                        end)
                                        pcall(function()
                                            local index = ui.highlight:saveHighlightFormatted(true, "none", nil)
                                            if index then
                                                local annotation = ui.annotation.annotations[index]
                                                if annotation then
                                                    annotation.note = text
                                                    ui:handleEvent(Event:new("AnnotationsModified",
                                                        { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
                                                end
                                            end
                                        end)
                                    end
                                end
                                local VocabNotes = package.loaded["vocab_notes"]
                                if not VocabNotes then
                                    UIManager:show(Notification:new{ text = _("Vocabulary notes not available.") })
                                    return
                                end
                                local book_title = ui and ui.document and ui.document.file
                                    and ui.document.file:match("([^/]+)%.[^.]+$") or ""
                                local existing = VocabNotes.hasWord(source_word)
                                if existing then
                                    VocabNotes.updateNote(source_word, text)
                                else
                                    VocabNotes.insertOrUpdate({
                                        word = source_word,
                                        book_title = book_title,
                                        time = os.time(),
                                        note = text,
                                        prev_context = prev_context,
                                        next_context = next_context,
                                        highlight = highlight,
                                    })
                                end
                                UIManager:show(Notification:new{
                                    text = _("Saved to vocabulary builder."),
                                })
                            end)
                            if not ok then
                                logger.warn("Vocab add error:", err)
                                UIManager:show(Notification:new{
                                    text = _("Error adding to vocabulary."),
                                })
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
            tap_close_callback = function()
                clearHighlight()
            end,
        }
        UIManager:show(popup)
    end
end

local orig_tv_init = TextViewer.init
function TextViewer:init(reinit)
    orig_tv_init(self, reinit)
    if self.ges_events and self.ges_events.HoldPanText
            and self.ges_events.HoldStartText and self.ges_events.HoldStartText[1] then
        self.ges_events.HoldPanText = {
            GestureRange:new{
                ges = "hold_pan",
                range = self.ges_events.HoldStartText[1].range,
                rate = hold_pan_rate,
            },
        }
    end
    if self._translator_highlight then
        setupTranslatorWidgets(self)
    end
end

local orig_showTranslation = Translator._showTranslation
function Translator:_showTranslation(text, ...)
    orig_showTranslation(self, text, ...)

    local top = UIManager._window_stack[#UIManager._window_stack]
    local tv = top and top.widget
    if not tv or not tv.scroll_text_w then return end

    tv._translator_highlight = true
    tv._source_word = text
    setupTranslatorWidgets(tv)
end

logger.info("Translator highlight patch applied successfully")
