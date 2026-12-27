local Translator = require("ui/translator")
local TextViewer = require("ui/widget/textviewer")
local TextBoxWidget = require("ui/widget/textboxwidget")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Event = require("ui/event")
local Device = require("device")
local Trapper = require("ui/trapper")
local T = require("ffi/util").template
local util = require("util")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local TextMenus = require("vocab_windows")
local DataStorage = require("datastorage")
local lookup_dir = DataStorage:getDataDir() .. "/patches/kindlehf/lookup/"
local Source = dofile(lookup_dir .. "source.lua")
local Selection = dofile(lookup_dir .. "selection.lua")
local saveVocabularySelection = package.loaded.vocab_selection
local Screen = Device.screen

local Actions = dofile(lookup_dir .. "reader-actions.lua")
local Format = dofile(lookup_dir .. "translation-format.lua")
local Request = dofile(lookup_dir .. "translation-request.lua")
local Commands = dofile(lookup_dir .. "translation-commands.lua")
local TranslationView = dofile(lookup_dir .. "translation-view.lua")
local Original = dofile(lookup_dir .. "translation-original.lua")
local Dock = dofile(lookup_dir .. "translation-dock.lua")

TranslationView.makeOriginalPreview = Original.preview
TranslationView.showOriginal = Original.show
TranslationView.showActions = Dock.showActions
TranslationView.updateDock = Dock.update

local function readSource(context)
    return Source.liveReader(context, context.reader and Actions.reader())
end

function TranslationView:addBookNote(text)
    local reader = readSource(self.context)
    local index, selection = Source.noteTarget(self.context, reader)
    if index or selection then Actions.editNote(reader.highlight, index, selection, text) end
end

local function noteAction(view, reader)
    local index, selection = Source.noteTarget(view.context, reader)
    if not index and not selection then return end
    return function(text) view:addBookNote(text) end
end

function TranslationView:onShowMenu()
    if self.child then return end
    local context = self.context
    local openCard = package.loaded.vocab_card
    local actions = Commands.menu(context, {
        full_text = function() return self.text end,
        open_card = self.vocabulary_saved and openCard and function()
            openCard(context.word, self, readSource(context))
        end,
        note = noteAction(self, readSource(context)),
        copy = Device:hasClipboard() and Actions.copy,
        settings = function() TextMenus.showTextMenu(self, nil, "child") end,
    }, _)
    self:showActions(actions)
end

function TranslationView:refreshVocabularyAction()
    local notes = package.loaded.vocab_notes
    local saved = notes and self.context.word and notes.hasWord(self.context.word)
    if saved == nil then return end
    self.vocabulary_saved = saved
end

function TranslationView:makeDockRows()
    return Dock.rows(self, Commands, Actions.copy)
end

local function lookup(reader, text, origin)
    reader:handleEvent(Event:new("LookupWord", text, nil, nil, nil, nil, nil, origin))
end

local function capture(word, reader, source, owner)
    local notes = package.loaded.vocab_notes
    if notes then return Actions.capture(notes, word, reader, source, owner) end
end

function TranslationView:selectionActions()
    local context, selected = self.context, self.selected_translation
    local reader = readSource(context)
    local token = {}
    self._selection_token = token
    local commands = Commands.selection(context, selected, {
        owner = self,
        current = function()
            return self._selection_token == token and self.selected_translation == selected
                and Windows.isActive(self) and (not reader or readSource(context) == reader)
        end,
        reader = readSource,
        source = Source.vocabularySelection,
        lookup = reader and reader.dictionary and lookup,
        capture = capture,
        note = noteAction(self, reader),
        copy = Device:hasClipboard() and Actions.copy,
        save = saveVocabularySelection,
        saved = function() self.vocabulary_saved = true end,
        clear = function() self:clearTranslationSelection() end,
    })
    commands.lookup_label = _("Look up")
    return Selection.buttons(commands, Layout, _)
end

function TranslationView:onCloseWidget()
    self._selection_token = nil
    self:closeChild()
    local live_reader = readSource(self.context)
    local highlight = Source.activeHighlight(self.context, live_reader)
    if highlight and not highlight.highlight_dialog then highlight:clear() end
    return TextViewer.onCloseWidget(self)
end

local function captureSource(text, from_highlight, index)
    return Source.translationContext(text, util.cleanupSelectedText(text), Actions.reader(), from_highlight, index)
end

local function hideSourceMenu(context)
    local highlight = Source.activeHighlight(context, readSource(context))
    if highlight and highlight.highlight_dialog then
        highlight:onClose(true)
        highlight.clear_id = nil
    end
end

local function clearHighlight(context, reader, detach)
    local highlight = Source.activeHighlight(context, reader)
    if highlight then
        if detach then context.detached_selection = true end
        highlight:onClose()
    end
end

local function showResult(translator, reader, context, detected_language, target_lang, display_text)
    local direction = T(_("%1 → %2"),
        translator:getLanguageName(detected_language, "?"),
        translator:getLanguageName(target_lang, "?"))
    Windows.show(reader, TranslationView:new{
        title = T(_("Translation · %1"), direction),
        title_multilines = true,
        text = Format.plain(context.translation, context.details),
        display_text = display_text,
        text_type = "lookup",
        height = math.floor(Screen:getHeight() * 0.9),
        context = context,
        add_default_buttons = false,
    })
end

local function requestPorts(translator, source_lang, target_lang)
    return {
        reader = readSource,
        hideMenu = hideSourceMenu,
        clearHighlight = clearHighlight,
        defer = function(run) return require("ui/network/manager"):willRerunWhenOnline(run) end,
        wrap = function(run) Trapper:wrap(run) end,
        query = function(text)
            local target = target_lang or translator:getTargetLanguage()
            local source = source_lang or translator:getSourceLanguage()
            local completed, result = Trapper:dismissableRunInSubprocess(function()
                return translator:loadPage(text, target, source)
            end, _("Querying translation service…"))
            return completed, result, source, target
        end,
        format = function(result) return Format.parse(result, _, TextBoxWidget) end,
        failure = function(completed)
            local message = completed and _("Translation failed.") or _("Translation interrupted.")
            UIManager:show(InfoMessage:new{ text = message })
        end,
        show = function(...) showResult(translator, ...) end,
    }
end

local original_show = Translator.showTranslation
function Translator:showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_show(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    local context = captureSource(text, from_highlight, index)
    Request.schedule(context, requestPorts(self, source_lang, target_lang))
end

local original_detailed = Translator._showTranslation
function Translator:_showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_detailed(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    local context = captureSource(text, from_highlight, index)
    return Request.run(context, requestPorts(self, source_lang, target_lang))
end
