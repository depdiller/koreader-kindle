local logger = require("logger")
logger.info("Applying KOA popup patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local Device = require("device")
local Screen = Device.screen
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

userpatch.registerPatchPluginFunc("koassistant", function()
    local ok, ChatGPTViewer = pcall(require, "koassistant_chatgptviewer")
    if not ok or not ChatGPTViewer then
        logger.warn("KOA popup patch: could not load koassistant_chatgptviewer")
        return
    end

    local orig_cgv_init = ChatGPTViewer.init
    function ChatGPTViewer:init()
        orig_cgv_init(self)
        local inner = self.scroll_text_w and
            (self.scroll_text_w.text_widget or self.scroll_text_w.htmlbox_widget)
        if inner and inner.onHoldReleaseText then
            local viewer = self
            local orig_onHoldRelease = inner.onHoldReleaseText
            inner.onHoldReleaseText = function(tw_self, callback, ges)
                if ges and ges.pos then
                    viewer._last_hold_pos = { x = ges.pos.x, y = ges.pos.y }
                end
                return orig_onHoldRelease(tw_self, callback, ges)
            end
        end
    end

    function ChatGPTViewer:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
        if self.text_selection_callback then
            self.text_selection_callback(text, hold_duration, start_idx, end_idx, to_source_index_func)
            return
        end
        self:showTextSelectionPopup(text)
    end

    function ChatGPTViewer:showTextSelectionPopup(text)
        local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
        local document_path = self.configuration and self.configuration.document_path
        local plugin = self._plugin
        local self_ref = self

        ChatGPTViewer.buildTextSelectionPopup(text, {
            ui = ui,
            plugin = plugin,
            document_path = document_path,
            configuration = self.configuration,
            original_highlighted_text = self.original_highlighted_text,
            hold_pos = self._last_hold_pos,
            scroll_text_w = self.scroll_text_w,
            append_to_notebook = function(selected_text)
                self_ref:appendSelectionToNotebook(selected_text)
            end,
            clear_highlight = function()
                self_ref:clearTextHighlight()
            end,
        })
    end

    function ChatGPTViewer.buildTextSelectionPopup(text, opts)
        local clear_highlight = opts.clear_highlight
        local dialog_ref = {}

        local function close_and_clear()
            if dialog_ref.dialog then
                UIManager:close(dialog_ref.dialog)
            end
            if clear_highlight then clear_highlight() end
        end

        local icon_row = {
            {
                icon = "hl.add-note",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    close_and_clear()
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
                    close_and_clear()
                    if Device:hasClipboard() then
                        Device.input.setClipboardText(text)
                        UIManager:show(Notification:new{
                            text = _("Copied to clipboard."),
                        })
                    end
                end,
            },
            {
                icon = "hl.dict",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    local ui_ref = opts.ui
                    if ui_ref and ui_ref.dictionary then
                        ui_ref.dictionary._koassistant_non_reader_lookup = true
                        ui_ref:handleEvent(Event:new("LookupWord", text))
                    end
                end,
            },
            {
                icon = "hl.vocab",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    close_and_clear()
                    local ok, err = pcall(function()
                        local source_word = opts.original_highlighted_text
                        if not source_word or source_word == "" then
                            source_word = text
                        end
                        if not source_word or source_word == "" then
                            UIManager:show(Notification:new{ text = _("No word to add.") })
                            return
                        end
                        local ui_ref = opts.ui or require("apps/reader/readerui").instance
                        local prev_context, next_context, highlight
                        if ui_ref and ui_ref.highlight then
                            if ui_ref.highlight.selected_text then
                                local sel = ui_ref.highlight.selected_text
                                if sel.text then
                                    local util = require("util")
                                    highlight = util.cleanupSelectedText(sel.text)
                                    if highlight == source_word then highlight = nil end
                                end
                                pcall(function()
                                    prev_context, next_context = ui_ref.highlight:getSelectedWordContext(15)
                                end)
                                pcall(function()
                                    local index = ui_ref.highlight:saveHighlightFormatted(true, "none", nil)
                                    if index then
                                        local annotation = ui_ref.annotation.annotations[index]
                                        if annotation then
                                            annotation.note = text
                                            ui_ref:handleEvent(Event:new("AnnotationsModified",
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
                        local book_title = ui_ref and ui_ref.document and ui_ref.document.file
                            and ui_ref.document.file:match("([^/]+)%.[^.]+$") or ""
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
        }

        local buttons = { icon_row }

        local document_path = opts.document_path
        if opts.append_to_notebook and document_path
                and document_path ~= "__GENERAL_CHATS__"
                and document_path ~= "__MULTI_BOOK_CHATS__" then
            local Notebook = require("koassistant_notebook")
            if Notebook.getPath(document_path) then
                table.insert(buttons, {
                    {
                        text = _("Add to notebook"),
                        font_size = 18,
                        font_bold = false,
                        callback = function()
                            close_and_clear()
                            opts.append_to_notebook(text)
                        end,
                    },
                })
            end
        end

        local hold_pos = opts.hold_pos
        local anchor_fn
        if hold_pos then
            local inner = opts.scroll_text_w and
                (opts.scroll_text_w.text_widget or opts.scroll_text_w.htmlbox_widget)
            local line_h = inner and inner.line_height_px or Screen:scaleBySize(30)
            local zone_h = math.floor(line_h * 1.5)
            local zone_y = hold_pos.y - math.floor(zone_h / 2)
            anchor_fn = function()
                local content = dialog_ref.dialog:getContentSize()
                if not content then return { x = hold_pos.x, y = zone_y, h = zone_h, w = 0 } end
                local anchor_x = hold_pos.x - math.floor(content.w / 2)
                anchor_x = math.max(0, math.min(anchor_x, Screen:getWidth() - content.w))
                return { x = anchor_x, y = zone_y, h = zone_h, w = 0 }
            end
        end

        dialog_ref.dialog = ButtonDialog:new{
            width_factor = 0.4,
            buttons = buttons,
            anchor = anchor_fn,
            dismissable = true,
            tap_close_callback = clear_highlight,
        }
        UIManager:show(dialog_ref.dialog)
    end

    logger.info("KOA popup patch applied successfully")
end)
