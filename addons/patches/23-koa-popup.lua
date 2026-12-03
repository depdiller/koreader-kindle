local logger = require("logger")
logger.info("Applying KOA popup patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Size = require("ui/size")
local Event = require("ui/event")
local util = require("util")
local saveVocabularySelection = package.loaded.vocab_selection
local Device = require("device")
local Screen = Device.screen
local _ = require("gettext")

local Layout = require("kindle_action_layout")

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

    local close_viewer = ChatGPTViewer.onCloseWidget
    function ChatGPTViewer:onCloseWidget()
        if self._text_selection_popup then
            UIManager:close(self._text_selection_popup)
            self._text_selection_popup = nil
        end
        return close_viewer(self)
    end

    function ChatGPTViewer:showTextSelectionPopup(text, hold_pos)
        if self._text_selection_popup then UIManager:close(self._text_selection_popup) end
        local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
        local document_path = self.configuration and self.configuration.document_path
        local self_ref = self

        self._text_selection_popup = ChatGPTViewer.buildTextSelectionPopup(text, {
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
            on_close = function()
                self_ref._text_selection_popup = nil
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

    function ChatGPTViewer.buildTextSelectionPopup(text, opts)
        local clear_highlight = opts.clear_highlight
        local dialog_ref = {}

        local function close_and_clear()
            if dialog_ref.dialog then
                UIManager:close(dialog_ref.dialog)
            end
            if clear_highlight then clear_highlight() end
        end

        local highlight = getBookHighlight(opts)
        local actions = {}
        if highlight and highlight.saveHighlightFormatted then
            actions[#actions + 1] = {
                id = "book_note",
                text = _("Add to book note…"),
                callback = function()
                    close_and_clear()
                    local highlight = getBookHighlight(opts)
                    if not highlight or not highlight.saveHighlightFormatted then return end
                    local previous = highlight.selected_text
                    highlight.selected_text = opts.selection
                    local ok, index = pcall(highlight.saveHighlightFormatted, highlight, true, "none", nil)
                    highlight.selected_text = previous
                    if ok and index then
                        highlight:editNote(index, true, text)
                    else
                        if not ok then logger.warn("KOA popup: failed to create note highlight", index) end
                        UIManager:show(Notification:new{ text = _("Failed to create highlight") })
                    end
                end,
            }
        end
        if Device:hasClipboard() then
            actions[#actions + 1] = {
                id = "copy_selection",
                text = _("Copy selection"),
                callback = function()
                    close_and_clear()
                    Device.input.setClipboardText(text)
                    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
                end,
            }
        end
        if opts.ui and opts.ui.dictionary then
            actions[#actions + 1] = {
                id = "lookup_selection",
                text = _("Dictionary"),
                callback = function()
                    close_and_clear()
                    local ui = opts.ui
                    ui.dictionary._koassistant_non_reader_lookup = true
                    ui:handleEvent(Event:new("LookupWord", text))
                end,
            }
        end
        local word = util.cleanupSelectedText(opts.original_highlighted_text or "")
        if saveVocabularySelection and word ~= "" and not word:find("%s") and not word:match("^[%p%d]+$") then
            actions[#actions + 1] = {
                id = "save_definition",
                text = _("Save as definition"),
                callback = function()
                    local highlight = getBookHighlight(opts)
                    saveVocabularySelection(word, text, highlight and opts.ui, highlight and opts.selection, {
                        on_saved = close_and_clear,
                    })
                end,
            }
        end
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
        if #actions == 0 then
            if clear_highlight then clear_highlight() end
            return
        end
        local screen_w = Screen:getWidth()
        local buttons, width = Layout.menu(actions, math.floor(screen_w * 0.8))

        local hold_pos = opts.hold_pos
        local anchor_fn
        if hold_pos then
            local inner = opts.scroll_text_w and
                (opts.scroll_text_w.text_widget or opts.scroll_text_w.htmlbox_widget)
            local line_h = inner and inner.line_height_px or Screen:scaleBySize(30)
            local top, bottom
            for _, rect in ipairs(inner and inner.highlight_rects or {}) do
                local y = inner.dimen.y + rect.y
                top = math.min(top or y, y)
                bottom = math.max(bottom or y + rect.h, y + rect.h)
            end
            local gap = Size.margin.small
            top = math.max(0, (top or hold_pos.y - math.floor(line_h / 2)) - gap)
            bottom = math.min(Screen:getHeight(), (bottom or top + line_h) + gap)
            anchor_fn = function()
                local content = dialog_ref.dialog:getContentSize()
                local anchor_x = math.floor(hold_pos.x - content.w / 2)
                anchor_x = math.max(0, math.min(anchor_x, screen_w - content.w))
                return { x = anchor_x, y = top, h = bottom - top, w = content.w }
            end
        end

        dialog_ref.dialog = ButtonDialog:new{
            width = width,
            buttons = buttons,
            anchor = anchor_fn,
            dismissable = true,
            tap_close_callback = clear_highlight,
            onCloseWidget = function(dialog)
                if opts.on_close then opts.on_close() end
                return ButtonDialog.onCloseWidget(dialog)
            end,
        }
        UIManager:show(dialog_ref.dialog)
        return dialog_ref.dialog
    end

    ChatGPTViewer._compact_selection_popup_installed = true
    logger.info("KOA popup patch applied successfully")
end)
