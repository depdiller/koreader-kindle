local logger = require("logger")
logger.info("Applying KOA popup patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local saveVocabularySelection = package.loaded.vocab_selection
local Device = require("device")
local Screen = Device.screen
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local Definition = saveVocabularySelection and dofile(
    require("datastorage"):getDataDir() .. "/patches/kindlehf/assistant/definition.lua")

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

    function ChatGPTViewer.closeTextSelectionPopup(owner)
        local menu = owner._text_selection_popup
        if menu then
            -- An old selection must not clear a newly drawn selection.
            menu.keep_selection = true
            Windows.close(menu)
        end
    end

    function ChatGPTViewer:showTextSelectionPopup(text, hold_pos)
        local ui = self._ui or (self.configuration and self.configuration._rerun_ui)
        local document_path = self.configuration and self.configuration.document_path
        local self_ref = self

        ChatGPTViewer.buildTextSelectionPopup(text, {
            owner = self,
            ui = ui,
            plugin = self._plugin,
            configuration = self.configuration,
            document_path = document_path,
            selection = self.selection_data,
            original_highlighted_text = self.original_highlighted_text,
            vocabulary_entry = self._vocabulary_entry,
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

    function ChatGPTViewer.buildTextSelectionPopup(text, opts)
        local clear_highlight, owner = opts.clear_highlight, opts.owner
        local dialog
        if owner then ChatGPTViewer.closeTextSelectionPopup(owner) end

        local function current()
            return Windows.isActive(dialog)
        end

        local function closeMenu()
            if UIManager:isWidgetShown(dialog) then UIManager:close(dialog) end
        end

        local highlight = getBookHighlight(opts)
        local actions = {}
        if highlight and highlight.saveBookNote then
            actions[#actions + 1] = {
                id = "book_note",
                text = _("Add to book note…"),
                callback = function()
                    closeMenu()
                    local highlight = getBookHighlight(opts)
                    if not highlight or not highlight.saveBookNote then return end
                    local ok, index = pcall(highlight.saveBookNote, highlight, opts.selection, true)
                    if ok and index then
                        highlight:editNote(index, true, text, owner)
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
                    closeMenu()
                    Device.input.setClipboardText(text)
                    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
                end,
            }
        end
        if opts.ui and opts.ui.dictionary then
            actions[#actions + 1] = {
                id = "lookup_selection",
                text = _("Look up"),
                callback = function()
                    closeMenu()
                    local context = owner and opts.vocabulary_entry
                        and { entry = opts.vocabulary_entry, parent = owner }
                    opts.ui:handleEvent(Event:new("LookupWord", text, nil, nil, nil, nil, nil, context))
                end,
            }
        end
        local query = opts.original_highlighted_text
        local word = Definition and Definition.word(opts.vocabulary_entry, query)
        if word then
            actions[#actions + 1] = {
                id = "save_definition",
                text = _("Save as definition"),
                callback = function()
                    local highlight = getBookHighlight(opts)
                    local action = opts.configuration and opts.configuration._rerun_action
                    local kind = Definition.kind(owner and owner.translate_view,
                        owner and owner.isDefinitionView and owner:isDefinitionView(), action)
                    saveVocabularySelection(word, text, highlight and opts.ui, highlight and opts.selection, {
                        owner = dialog, current = current,
                        entry = opts.vocabulary_entry,
                        definition_kind = kind,
                        definition_word = query,
                        on_saved = function()
                            closeMenu()
                            if owner and owner.refreshVocabularyAction then owner:refreshVocabularyAction() end
                        end,
                    })
                end,
            }
        end
        if opts.plugin and opts.ui and opts.configuration then
            actions[#actions + 1] = {
                id = "translate_selection",
                text = _("Translate"),
                callback = function()
                    closeMenu()
                    local action = require("prompts/actions").getById("translate")
                    local config = {}
                    for key, value in pairs(opts.configuration) do config[key] = value end
                    config.features = {}
                    for key, value in pairs(opts.configuration.features or {}) do
                        if key ~= "selection_data" then config.features[key] = value end
                    end
                    config.features._no_context_available = true
                    config.features.is_full_page_translate = nil
                    config.features.compact_view = nil
                    config.features.dictionary_view = nil
                    config.features.minimal_buttons = nil
                    require("koassistant_dialogs").executeDirectAction(
                        opts.ui, action, text, config, opts.plugin, nil, opts.vocabulary_entry, owner)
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
                    callback = function()
                        closeMenu()
                        opts.append_to_notebook(text)
                    end,
                }
            end
        end
        if #actions == 0 then
            if clear_highlight then clear_highlight() end
            return
        end
        for _, action in ipairs(actions) do
            local run = action.callback
            action.callback = function(...)
                if current() then return run(...) end
            end
        end
        local screen_w = Screen:getWidth()
        local buttons, width = Layout.selectionMenu(actions, math.min(Screen:scaleBySize(356), math.floor(screen_w * 0.9)))

        local scroll = opts.scroll_text_w or (owner and owner.scroll_text_w)
        local inner = scroll and (scroll.text_widget or scroll.htmlbox_widget)
        local selection = Layout.textSelection(inner)
        local pos = opts.hold_pos
        local trigger = pos and { x = pos.x, y = pos.y, w = 1, h = 1 } or selection[#selection]

        dialog = ButtonDialog:new{
            width = width,
            buttons = buttons,
            dismissable = true,
            onCloseWidget = function(closing)
                if clear_highlight and not closing.keep_selection and not Windows.isClosing(owner) then
                    clear_highlight()
                end
                if opts.on_close then opts.on_close() end
                return ButtonDialog.onCloseWidget(closing)
            end,
        }
        Layout.installWrappedLabels(dialog)
        if trigger then
            Layout.attach(dialog, trigger, {
                selection = selection,
                keep_selection_visible = true,
                protected = opts.protected,
            }, owner)
        end
        Windows.show(owner, dialog, "_text_selection_popup")
        return dialog
    end

    ChatGPTViewer._compact_selection_popup_installed = true
    logger.info("KOA popup patch applied successfully")
end)
