local Translator = require("ui/translator")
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

local Actions = dofile(lookup_dir .. "reader-actions.lua")
local Format = dofile(lookup_dir .. "translation-format.lua")
local Request = dofile(lookup_dir .. "translation-request.lua")
local Commands = dofile(lookup_dir .. "translation-commands.lua")
local Bridge = dofile(lookup_dir .. "pin-translation.lua")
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

function TranslationView:currentSource()
    return Windows.isActive(self) and Bridge.current(self)
        and (not self.context.live_range or readSource(self.context) ~= nil)
end

function TranslationView:addBookNote(text)
    if not Bridge.canWrite(self.context) then return end
    local reader = readSource(self.context)
    local index, selection = Source.noteTarget(self.context, reader)
    if index or selection then Actions.editNote(reader.highlight, index, selection, text) end
end

local function noteAction(view, reader)
    if not Bridge.canWrite(view.context) then return end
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
    self:guardCallbacks({ actions }, "_menu_token")
    self:showActions(actions)
end

function TranslationView:makeDockRows()
    local rows = Dock.rows(self, Commands, Actions.copy)
    self:guardCallbacks(rows, "_dock_token")
    return rows
end

local function nestedLookup(view)
    return function(reader, text, origin)
        if view.context.live_range and not origin then origin = { parent = view } end
        reader:handleEvent(Event:new("LookupWord", text, nil, nil, nil, nil, nil, origin))
    end
end

local function capture(word, reader, source, owner)
    if not Bridge.canWrite(owner.context) then return end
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
                and self:currentSource() and (not reader or readSource(context) == reader)
        end,
        reader = readSource,
        source = Source.vocabularySelection,
        lookup = reader and reader.dictionary and nestedLookup(self),
        capture = capture,
        note = noteAction(self, reader),
        copy = Device:hasClipboard() and Actions.copy,
        save = Bridge.saveAction(context, saveVocabularySelection),
        saved = function() self.vocabulary_saved = true end,
        clear = function() self:clearTranslationSelection() end,
    })
    commands.lookup_label = _("Look up")
    return Selection.buttons(commands, Layout, _)
end

function TranslationView:releaseSource()
    if Bridge.detach(self, Windows) then return end
    local highlight = Source.activeHighlight(self.context, readSource(self.context))
    if highlight and not highlight.highlight_dialog then highlight:clear() end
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
    local text = Format.plain(context.translation, context.details)
    local view = TranslationView.create(context, T(_("Translation · %1"), direction), text, display_text)
    Bridge.attach(view, reader)
    Windows.show(reader, view)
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

package.loaded.kindle_pin_translation = Bridge.adapter(captureSource, function(context)
    Request.schedule(context, requestPorts(Translator))
end, Source.snapshot)

local original_show = Translator.showTranslation
function Translator:showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_show(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    local context = captureSource(text, from_highlight, index)
    Bridge.ordinary(context, Source.snapshot)
    Request.schedule(context, requestPorts(self, source_lang, target_lang))
end

local original_detailed = Translator._showTranslation
function Translator:_showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_detailed(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    local context = captureSource(text, from_highlight, index)
    Bridge.ordinary(context, Source.snapshot)
    return Request.run(context, requestPorts(self, source_lang, target_lang))
end
