local logger = require("logger")
logger.info("Applying KOA popup patch")

local userpatch = require("userpatch")
local UIManager = require("ui/uimanager")
local ButtonDialog = require("ui/widget/buttondialog")
local saveVocabularySelection = package.loaded.vocab_selection
local Device = require("device")
local Screen = Device.screen
local _ = require("gettext")

local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local modules = require("datastorage"):getDataDir() .. "/patches/kindlehf/assistant/"
local Definition = saveVocabularySelection and dofile(modules .. "definition.lua")
local Actions = dofile(modules .. "selection-actions.lua")

local function addCommands(opts, text, add, save)
    local highlight = opts.ui and Actions.bookHighlight(opts)
    if highlight and highlight.saveBookNote then
        add("book_note", _("Add to book note…"), function()
            Actions.createNote(opts, text)
        end)
    end
    if Device:hasClipboard() then
        add("copy_selection", _("Copy selection"), function() Actions.copy(text) end)
    end
    if opts.ui and opts.ui.dictionary then
        add("lookup_selection", _("Look up"), function() Actions.lookup(opts, text) end)
    end
    local query = opts.original_highlighted_text
    local word = Definition and Definition.word(opts.vocabulary_entry, query)
    if word then
        add("save_definition", _("Save as definition"), function() save(word, query) end, true)
    end
    if opts.plugin and opts.ui and opts.configuration then
        add("translate_selection", _("Translate"), function() Actions.translate(opts, text) end)
    end
    if opts.append_to_notebook and Actions.canAppend(opts.document_path) then
        add(nil, _("Add to notebook"), function() opts.append_to_notebook(text) end)
    end
end

local function selectionDialog(opts, actions)
    local clear_highlight, owner = opts.clear_highlight, opts.owner
    local screen_w = Screen:getWidth()
    local buttons, width = Layout.selectionMenu(actions, math.min(Screen:scaleBySize(356), math.floor(screen_w * 0.9)))

    local scroll = opts.scroll_text_w or (owner and owner.scroll_text_w)
    local inner = scroll and (scroll.text_widget or scroll.htmlbox_widget)
    local selection = Layout.textSelection(inner)
    local pos = opts.hold_pos
    local trigger = pos and { x = pos.x, y = pos.y, w = 1, h = 1 } or selection[#selection]

    local dialog = ButtonDialog:new{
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
    return dialog
end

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
                self:appendSelectionToNotebook(selected_text)
            end,
            clear_highlight = function()
                self:clearTextHighlight()
            end,
        })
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

        local actions = {}
        local function add(id, label, run, keep_open)
            actions[#actions + 1] = {
                id = id,
                text = label,
                callback = function()
                    if not current() then return end
                    if not keep_open then closeMenu() end
                    run()
                end,
            }
        end
        -- Only a committed save dismisses the selection. Failed writes can be retried.
        addCommands(opts, text, add, function(word, query)
            local highlight = opts.ui and Actions.bookHighlight(opts)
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
        end)
        if #actions == 0 then
            if clear_highlight then clear_highlight() end
            return
        end
        dialog = selectionDialog(opts, actions)
        Windows.show(owner, dialog, "_text_selection_popup")
        return dialog
    end

    ChatGPTViewer._compact_selection_popup_installed = true
    logger.info("KOA popup patch applied successfully")
end)
