local logger = require("logger")
logger.info("Applying tidy dictionary patch")

local DictQuickLookup = require("ui/widget/dictquicklookup")
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
local ButtonTable = require("ui/widget/buttontable")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local DataStorage = require("datastorage")
local lookup_dir = DataStorage:getDataDir() .. "/patches/kindlehf/lookup/"
local Source = dofile(lookup_dir .. "source.lua")
local Selection = dofile(lookup_dir .. "selection.lua")
local saveVocabularySelection = package.loaded.vocab_selection
local _ = require("gettext")
local Actions = dofile(lookup_dir .. "reader-actions.lua")
local Toolbar = dofile(lookup_dir .. "dictionary-toolbar.lua")
local Buttons = dofile(lookup_dir .. "dictionary-buttons.lua")
local Heading = dofile(lookup_dir .. "dictionary-heading.lua")
local Definition = dofile(lookup_dir .. "dictionary-selection.lua")

DictQuickLookup.adjustLookupEditButtonSpec = Heading.adjustEditButton
DictQuickLookup.updateVocabularyStatus = Heading.update

local orig_ButtonTable_init = ButtonTable.init
function ButtonTable:init()
    local owner = self.show_parent
    if self.zero_sep and getmetatable(owner) == DictQuickLookup and not owner.is_wiki
            and not owner.is_wiki_fullpage and Device:isTouchDevice() then
        self.buttons = Buttons.rows(Toolbar, owner, self.buttons, self.width)
    end
    orig_ButtonTable_init(self)
end

local function getBookSelection(popup)
    local current = popup._book_selection and popup._book_document and Actions.reader()
    return Source.dictionarySelection(popup.ui, popup._book_document, popup.highlight, popup._book_selection, current)
end

local function clearBookSelection(popup)
    if getBookSelection(popup) then popup.highlight:clear() end
end

local orig_onClose = DictQuickLookup.onClose
function DictQuickLookup:onClose(keep_selection)
    -- Let the native Save and window handoff callbacks run before clearing.
    if self._layout_highlight then self:_layout_highlight(keep_selection) end
    self._closing_lookup = true
    local owns_selection = self._book_selection ~= nil
    local ok, result = pcall(orig_onClose, self, keep_selection or owns_selection)
    self._closing_lookup = nil
    if owns_selection and not keep_selection and not UIManager:isWidgetShown(self) then clearBookSelection(self) end
    if not ok then error(result, 0) end
    return result
end

function ReaderDictionary:captureVocabularyLookup(word, highlight)
    local notes = package.loaded.vocab_notes
    local reader = self.ui
    local selection = highlight and highlight.selected_text
    if not (notes and selection and reader.document and highlight == reader.highlight and not self.is_wiki) then
        return
    end
    word = Source.dictionaryWord(word, selection.text)
    return Actions.capture(notes, word, reader, selection)
end

local original_showDict = ReaderDictionary.showDict
function ReaderDictionary:showDict(word, results, boxes, link, close_callback, lookup_context)
    local previous = self.dict_window
    original_showDict(self, word, results, boxes, link, close_callback, lookup_context)
    local window = self.dict_window
    if window and window ~= previous then
        window._kindle_lookup_source = self
        if not window.is_wiki and self.ui.document then Windows.track(self.ui, window) end
    end
end

local function definitionText(popup)
    return popup.stw_widget and popup.stw_widget.text_widget
        or popup.shw_widget and popup.shw_widget.htmlbox_widget
end

local orig_onCloseWidget = DictQuickLookup.onCloseWidget
function DictQuickLookup:onCloseWidget()
    -- The definition widget can still have a delayed redraw after its menu closes.
    local text_w = definitionText(self)
    if text_w then text_w:unscheduleClearHighlightAndRedraw() end
    local close_callback
    if not self._closing_lookup then
        if self._is_temporary_large_window then DictQuickLookup.temp_large_window_request = nil end
        for menu in pairs(self.menu_opened) do UIManager:close(menu) end
        self.menu_opened = {}
        clearBookSelection(self)
        -- Direct close bypasses the callback that closes the source window
        -- after expanding the lookup, or clears a parent lookup's selection.
        close_callback = self.dict_close_callback
        self.dict_close_callback = nil
    end
    self._layout_binding = nil
    Heading.free(self)
    local result = orig_onCloseWidget(self)
    local source = self._kindle_lookup_source
    if source and source.dict_window == self then source.dict_window = nil end
    self._kindle_lookup_source = nil
    if close_callback then
        local ok, err = pcall(close_callback)
        if not ok then logger.warn("Dictionary close callback failed:", err) end
    end
    local context = self.vocabulary_lookup_context
    local parent = context and context.parent
    if parent and parent.refreshVocabularyAction and UIManager:isWidgetShown(parent) then
        parent:refreshVocabularyAction()
    end
    return result
end

local orig_onTap = DictQuickLookup.onTap
function DictQuickLookup:onTap(arg, ges)
    if self.openVocabularyCards and self._vocabulary_status_hit
            and ges.pos:intersectWith(self._vocabulary_status_hit) then
        self:openVocabularyCards()
        return true
    end
    return orig_onTap(self, arg, ges)
end

local orig_update = DictQuickLookup.update
function DictQuickLookup:update()
    Windows.closeChildren(self)
    -- KOReader can reuse the same selection widget for the next definition.
    local text_w = definitionText(self)
    if text_w then
        text_w:unscheduleClearHighlightAndRedraw()
        text_w:clearHighlight()
    end
    orig_update(self)
    if self._layout_sync and self:_layout_sync() then return end
    if self.refreshVocabularyAction then self:refreshVocabularyAction() end
end

local function showDefinition(dict, highlight, lookup, text, position)
    local popup
    local reader = dict.ui
    local document = reader and reader.document
    local article = dict.results[dict.dict_index]
    local word, entry, headword = Source.dictionaryDefinition(
        dict.vocabulary_lookup_context, dict.word, dict.lookupword, article)
    local save_note = highlight and highlight.saveBookNote
    local commands = Definition.commands({
        word = word, text = text, reader = reader, entry = entry, headword = headword,
    }, {
        current = function()
            return dict._definition_popup == popup and Windows.isActive(popup)
                and dict.results[dict.dict_index] == article
                and (not reader or reader.document == document)
        end,
        popup = function() return popup end,
        close = function(keep)
            if keep then popup.keep_selection = true end
            UIManager:close(popup)
        end,
        source = function()
            local selection = getBookSelection(dict)
            if selection and selection.pos0 and selection.pos1 then return selection end
        end,
        edit = save_note and function(selection, note)
            Actions.editNote(highlight, nil, selection, note, save_note)
        end,
        lookup = lookup,
        copy = Device:hasClipboard() and Actions.copy,
        save = saveVocabularySelection,
        refresh = function()
            if dict.refreshVocabularyAction then dict:refreshVocabularyAction() end
        end,
    })
    commands.lookup_label = _("Dictionary")
    local icons, labels = Selection.buttons(commands, Layout, _)
    popup = Buttons.definition(dict, definitionText(dict), position, icons, labels)
    Windows.show(dict, popup, "_definition_popup")
    if UIManager:isWidgetShown(popup) then Layout.refresh.shown(popup) end
end

local orig_init = DictQuickLookup.init
function DictQuickLookup:init()
    orig_init(self)

    if not self.is_wiki and self.highlight and self.ui then
        self._book_selection = self.highlight.selected_text
        self._book_document = self.ui.document
    end
    local hold_release = self.ges_events and self.ges_events.HoldReleaseText
    if self.is_wiki or self.is_wiki_fullpage or not hold_release then return end
    self.note_editor_owner = true
    Heading.install(self)
    Buttons.bindDefinition(self, hold_release, showDefinition)
end

logger.info("Tidy dictionary patch applied successfully")
