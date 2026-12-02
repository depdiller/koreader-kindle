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

    if ChatGPTViewer._compact_selection_popup_installed then return end

    local orig_handleEvent = ChatGPTViewer.handleEvent
    function ChatGPTViewer:handleEvent(event)
        if event.handler ~= "onHoldReleaseText" then
            return orig_handleEvent(self, event)
        end
        local gesture = event.args[2]
        self._selection_hold_pos = gesture and gesture.pos
        local ok, handled = pcall(orig_handleEvent, self, event)
        self._selection_hold_pos = nil
        if not ok then error(handled, 0) end
        return handled
    end

    function ChatGPTViewer:handleTextSelection(text, hold_duration, start_idx, end_idx, to_source_index_func)
        local hold_pos = self._selection_hold_pos
        self._selection_hold_pos = nil
        if self.text_selection_callback then
            return self.text_selection_callback(text, hold_duration, start_idx, end_idx, to_source_index_func)
        end
        if text and text ~= "" then self:showTextSelectionPopup(text, hold_pos) end
    end

    function ChatGPTViewer:showTextSelectionPopup(text, hold_pos)
        local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
        local document_path = self.configuration and self.configuration.document_path
        local self_ref = self

        ChatGPTViewer.buildTextSelectionPopup(text, {
            ui = ui,
            plugin = self._plugin,
            configuration = self.configuration,
            document_path = document_path,
            selection = self.selection_data,
            original_highlighted_text = self.original_highlighted_text,
            hold_pos = hold_pos,
            scroll_text_w = self.scroll_text_w,
            append_to_notebook = function(selected_text)
                self_ref:appendSelectionToNotebook(selected_text)
            end,
            clear_highlight = function()
                self_ref:clearTextHighlight()
            end,
        })
    end

    local function getBookHighlight(opts)
        local ui = opts.ui
        if ui and ui == require("apps/reader/readerui").instance
                and ui.document and ui.document.file == opts.document_path
                and opts.selection and opts.selection.pos0 and opts.selection.pos1 then
            return ui.highlight
        end
    end

    local function withSelection(highlight, selection, action, ...)
        local previous = highlight.selected_text
        highlight.selected_text = selection
        local ok, first, second = pcall(action, highlight, ...)
        highlight.selected_text = previous
        if not ok then error(first, 0) end
        return first, second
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
                enabled = getBookHighlight(opts) ~= nil,
                callback = function()
                    close_and_clear()
                    local highlight = getBookHighlight(opts)
                    if highlight then
                        local index = withSelection(highlight, opts.selection,
                            highlight.saveHighlightFormatted, true, "none", nil)
                        if index then highlight:editNote(index, true, text) end
                    end
                end,
            },
            {
                icon = "hl.copy",
                enabled = Device:hasClipboard(),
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
                enabled = opts.ui ~= nil and opts.ui.dictionary ~= nil,
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    close_and_clear()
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
                        local VocabNotes = package.loaded["vocab_notes"]
                        if not VocabNotes then
                            UIManager:show(Notification:new{ text = _("Vocabulary notes not available.") })
                            return
                        end
                        local highlight = getBookHighlight(opts)
                        local entry = {
                            word = source_word,
                            book_title = highlight and VocabNotes.getBookTitle(opts.ui),
                            note = text,
                            time = os.time(),
                        }
                        if highlight then
                            local selected_text = require("util").cleanupSelectedText(opts.selection.text)
                            if selected_text ~= source_word then entry.highlight = selected_text end
                            entry.prev_context, entry.next_context = withSelection(highlight, opts.selection,
                                highlight.getSelectedWordContext, 15)
                        end
                        local saved, save_error = VocabNotes.saveDefinition(entry)
                        if not saved then error(save_error or "could not save vocabulary definition", 0) end
                        if highlight then
                            local note_saved, note_error = pcall(function()
                                local index = withSelection(highlight, opts.selection,
                                    highlight.saveHighlightFormatted, true, "none", nil)
                                local annotation = index and opts.ui.annotation.annotations[index]
                                if not annotation then error("could not save book note", 0) end
                                annotation.note = text
                                opts.ui:handleEvent(Event:new("AnnotationsModified",
                                    { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
                            end)
                            if not note_saved then
                                logger.warn("KOAssistant vocabulary saved, book note failed:", note_error)
                                UIManager:show(Notification:new{
                                    text = _("Saved to vocabulary builder, but the book note could not be saved."),
                                })
                                return
                            end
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

        local actions = {}
        if opts.plugin and opts.ui and opts.configuration then
            actions[#actions + 1] = {
                text = _("Translate"),
                callback = function()
                    close_and_clear()
                    local action = require("prompts/actions").getById("translate")
                    local config = {}
                    for key, value in pairs(opts.configuration) do config[key] = value end
                    config.features = {}
                    for key, value in pairs(opts.configuration.features or {}) do
                        if key ~= "selection_data" then config.features[key] = value end
                    end
                    require("koassistant_dialogs").executeDirectAction(opts.ui, action, text, config, opts.plugin)
                end,
            }
        end
        local document_path = opts.document_path
        if opts.append_to_notebook and document_path
                and document_path ~= "__GENERAL_CHATS__"
                and document_path ~= "__MULTI_BOOK_CHATS__" then
            local Notebook = require("koassistant_notebook")
            if Notebook.getPath(document_path) then
                actions[#actions + 1] = {
                    text = _("Add to notebook"),
                    font_size = 18,
                    font_bold = false,
                    callback = function()
                        close_and_clear()
                        opts.append_to_notebook(text)
                    end,
                }
            end
        end
        if #actions > 0 then buttons[#buttons + 1] = actions end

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

    ChatGPTViewer._compact_selection_popup_installed = true
    logger.info("KOA popup patch applied successfully")
end)
