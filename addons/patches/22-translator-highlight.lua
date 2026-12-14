local Translator = require("ui/translator")
local TextViewer = require("ui/widget/textviewer")
local TitleBar = require("ui/widget/titlebar")
local TextBoxWidget = require("ui/widget/textboxwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ButtonTable = require("ui/widget/buttontable")
local ButtonDialog = require("ui/widget/buttondialog")
local FrameContainer = require("ui/widget/container/framecontainer")
local RightContainer = require("ui/widget/container/rightcontainer")
local OverlapGroup = require("ui/widget/overlapgroup")
local IconWidget = require("ui/widget/iconwidget")
local BD = require("ui/bidi")
local VerticalGroup = require("ui/widget/verticalgroup")
local VerticalSpan = require("ui/widget/verticalspan")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local Device = require("device")
local Font = require("ui/font")
local logger = require("logger")
local Size = require("ui/size")
local Trapper = require("ui/trapper")
local T = require("ffi/util").template
local util = require("util")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")
local Windows = require("kindle_dialog_ownership")
local TextMenus = require("vocab_windows")
local saveVocabularySelection = package.loaded.vocab_selection
local Screen = Device.screen

local function sourceWord(text)
    local word = util.cleanupSelectedText(text)
    if word ~= "" and not word:find("%s") and not word:match("^[%p%d]+$") then return word end
end

local function readSource(context)
    local reader = context.reader
    if not reader or require("apps/reader/readerui").instance ~= reader
            or reader.document ~= context.document then return end
    return reader
end

local function sourceSelection(context, reader)
    local highlight = context.selection and reader and reader.highlight
    if highlight and highlight.selected_text == context.selection then
        return highlight
    end
end

local function resultSelection(context, reader)
    local selection = context.selection
    if selection and selection.pos0 and selection.pos1
            and (sourceSelection(context, reader) or (reader and context.detached_selection)) then
        return selection
    end
end

local function sourceAnnotation(context, reader)
    local index = context.annotation_index
    if reader and index and context.annotation
            and reader.annotation.annotations[index] == context.annotation then
        return index
    end
end

local function vocabularySelection(context, reader)
    return resultSelection(context, reader) or (sourceAnnotation(context, reader) and context.annotation)
end

local function copy(text)
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
end

local function copyButton(id, label, callback)
    return Layout.selectionIcon({ id = id, text = label, callback = callback }, "copy_selection")
end

local TranslationView = TextViewer:extend{ note_editor_owner = true, frame_refresh_mode = "ui" }

function TranslationView:closeChild()
    Windows.close(self.child)
end

function TranslationView:showChild(child)
    Windows.show(self, child, "child")
end

local OriginalViewer = Quote.viewer:extend{}

function OriginalViewer:findDialog()
    TextViewer.findDialog(self)
    for widget in UIManager:topdown_widgets_iter() do
        if widget == self then break end
        if widget.getInputText then
            Windows.track(self, widget)
            break
        end
    end
end

function OriginalViewer:init(reinit)
    Quote.viewer.init(self, reinit)
    Layout.fitTitleMenuTarget(self.titlebar)
end

function OriginalViewer:onShowMenu()
    TextMenus.showTextMenu(self, nil, "text_menu")
end

function TranslationView:showOriginal()
    local browser = OriginalViewer:new{
        title = _("Original text"),
        text = self.context.original,
        text_type = "lookup",
    }
    self:showChild(browser)
end

function TranslationView:addBookNote(text)
    local context = self.context
    local reader = readSource(context)
    local index = sourceAnnotation(context, reader)
    if index then
        reader.highlight:editNote(index, false, text)
        return
    end
    local selection = not context.annotation_index and resultSelection(context, reader)
    if selection then
        index = reader.highlight:saveBookNote(selection, true)
        if index then reader.highlight:editNote(index, true, text) end
    end
end

function TranslationView:showActions(actions)
    local menu
    local rows = {}
    local gap = Size.margin.default
    local max_width = math.min(self.width - 2 * gap, Screen:scaleBySize(340))
    local frame_padding = 2 * (Size.border.window + Size.padding.button)
    local available = max_width - frame_padding
    local width = 0
    for _, action in ipairs(actions) do
        local item = {
            id = action.id, text = action.text, align = "left", font_size = 18, font_bold = false,
            callback = function()
                UIManager:close(menu)
                action.callback()
            end,
        }
        local measured = Layout.measure(item, Layout.target())
        width = math.min(available, math.max(width, measured))
        rows[#rows + 1] = { item }
    end
    for _, row in ipairs(rows) do
        if not Layout.fit(row, width) then
            row[1].width = width
            Layout.wrapLabel(row[1], 3)
        end
    end
    menu = ButtonDialog:new{ width = width + frame_padding, buttons = rows }
    Layout.installWrappedLabels(menu)
    Layout.attachTitleMenu(menu, self.titlebar, self, Layout.textSelection(self.scroll_text_w.text_widget))
    self:showChild(menu)
end

function TranslationView:onShowMenu()
    if self.child then return end
    local context = self.context
    local actions = {}
    local openCard = package.loaded.vocab_card
    if self.vocabulary_saved and openCard then
        actions[#actions + 1] = {
            id = "view_card", text = _("View card"),
            callback = function() openCard(context.word, self, readSource(context)) end,
        }
    end
    local reader = readSource(context)
    if sourceAnnotation(context, reader) or (not context.annotation_index and resultSelection(context, reader)) then
        actions[#actions + 1] = {
            id = "book_note", text = _("Add note…"),
            callback = function() self:addBookNote(context.translation) end,
        }
    end
    if Device:hasClipboard() then
        actions[#actions + 1] = { text = _("Copy original"), callback = function() copy(context.original) end }
        actions[#actions + 1] = {
            text = _("Copy original and translation"),
            callback = function() copy(context.original .. "\n\n" .. context.translation) end,
        }
        if context.details ~= "" then
            actions[#actions + 1] = {
                text = _("Copy all with details"),
                callback = function() copy(context.original .. "\n\n" .. self.text) end,
            }
        end
    end
    actions[#actions + 1] = {
        text = _("Text settings…"),
        callback = function() TextMenus.showTextMenu(self, nil, "child") end,
    }
    self:showActions(actions)
end

function TranslationView:refreshVocabularyAction()
    local notes = package.loaded.vocab_notes
    local saved = notes and self.context.word and notes.hasWord(self.context.word)
    if saved == nil then return end
    self.vocabulary_saved = saved
end

function TranslationView:makeDockRows()
    local context = self.context
    local note
    local reader = readSource(context)
    if self.selected_translation and (sourceAnnotation(context, reader)
            or (not context.annotation_index and resultSelection(context, reader))) then
        note = {
            id = "book_note",
            text = _("Add note…"),
            callback = function() self:addBookNote(self.selected_translation or context.translation) end,
        }
    end

    local actions = {}
    if self.selected_translation then
        local selected = self.selected_translation
        if Device:hasClipboard() then
            actions[#actions + 1] = copyButton("copy_selection", _("Copy selection"), function()
                self:clearTranslationSelection()
                copy(selected)
            end)
        end
        if context.word and saveVocabularySelection then
            actions[#actions + 1] = {
                id = "save_definition", text = _("Save as definition"),
                callback = function()
                    local live_reader = readSource(context)
                    saveVocabularySelection(context.word, selected, live_reader, vocabularySelection(context, live_reader), {
                        owner = self,
                        definition_kind = "translate",
                        on_saved = function()
                            self.vocabulary_saved = true
                            self:clearTranslationSelection()
                        end,
                    })
                end,
            }
        end
        if reader and reader.dictionary then
            table.insert(actions, 1, Layout.selectionIcon({
                id = "lookup_selection", text = _("Look up"),
                callback = function()
                    self:clearTranslationSelection()
                    local live_reader = readSource(context)
                    if not live_reader then return end
                    local lookup_context
                    local notes = package.loaded.vocab_notes
                    local source = vocabularySelection(context, live_reader)
                    if notes and context.word and source then
                        local ok, entry = pcall(notes.capture, context.word, nil, live_reader, source)
                        if ok then
                            lookup_context = { entry = entry, parent = self }
                        else
                            logger.warn("Translate: failed to capture Vocabulary source", entry)
                        end
                    end
                    live_reader:handleEvent(Event:new("LookupWord", selected, nil, nil, nil, nil, nil, lookup_context))
                end,
            }))
        end
        if note then
            note.text = _("Add to book note…")
            table.insert(actions, reader and reader.dictionary and 2 or 1, Layout.selectionIcon(note))
        end
        actions[#actions + 1] = {
            id = "cancel_selection", text = _("Cancel selection"), callback = function() self:clearTranslationSelection() end,
        }
    else
        if Device:hasClipboard() then
            actions[#actions + 1] = {
                id = "copy_translation", text = _("Copy translation"),
                callback = function() copy(context.translation) end,
            }
        end
    end

    if self.original_truncated and not Device:isTouchDevice() then
        table.insert(actions, 1, {
            id = "read_full_original",
            text = _("Read full original…"),
            callback = function() self:showOriginal() end,
        })
    end
    if #actions == 0 then
        actions[1] = { text = _("Close"), callback = function() self:onClose() end }
    end
    for _, action in ipairs(actions) do
        action.font_size = action.font_size or 18
        action.font_bold = action.id == "save_definition"
        if not self.selected_translation then action.label_padding = math.ceil(Layout.target() / 4) end
    end
    local width = self.width - 2 * self.button_padding
    local show_separators = self.selected_translation ~= nil
    if Layout.fit(actions, width, show_separators) then return { actions } end
    local second = { table.remove(actions) }
    if #actions > 0 and Layout.fit(actions, width, show_separators) and Layout.fit(second, width, show_separators) then
        return { actions, second }
    end
    actions[#actions + 1] = second[1]
    local rows = {}
    for _, action in ipairs(actions) do
        local row = { action }
        Layout.fit(row, width, show_separators)
        rows[#rows + 1] = row
    end
    return rows
end

function TranslationView:updateDock()
    local group = self.frame[1]
    local dock = group[#group]
    local buttons = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = self:makeDockRows(),
        zero_sep = true,
        show_parent = self,
    }
    local dock_height = buttons:getSize().h
    if dock_height ~= dock.dimen.h and not self.selected_translation then
        buttons:free()
        UIManager:setDirty("all", self.frame_refresh_mode, self.frame.dimen)
        return TextViewer.reinit(self)
    end
    self.button_table:free()
    self.button_table = buttons
    dock[1] = buttons
    dock.dimen.h = dock_height
    group:resetLayout()
    if self.movable.dimen then self.movable.dimen.h = self.frame:getSize().h end
    self:onShow()
end

function TranslationView:clearTranslationSelection()
    if not self.selected_translation then return end
    self.selected_translation = nil
    local text_widget = self.scroll_text_w.text_widget
    if text_widget:clearHighlight() then text_widget:redrawHighlight() end
    self:updateDock()
end

function TranslationView:handleTextSelection(text)
    self.selected_translation = text
    self:updateDock()
end

function TranslationView:handleEvent(event)
    local gesture = event.handler == "onGesture" and event.args[1]
    local preview = self.original_preview and self.original_preview.dimen
    -- The title controls' padded hit targets reach into the source panel.
    if not UIManager._input_gestures_disabled and self.original_truncated and preview
            and gesture and gesture.ges == "tap"
            and gesture.pos:intersectWith(preview) then
        self:showOriginal()
        return true
    end
    return TextViewer.handleEvent(self, event)
end

function TranslationView:onTapClose(arg, gesture)
    if self.selected_translation and gesture.pos:intersectWith(self.textw.dimen) then
        self:clearTranslationSelection()
        return true
    end
    return TextViewer.onTapClose(self, arg, gesture)
end

function TranslationView:fitHeight(text, maximum)
    if #text > 2048 then return maximum end
    local text_types = G_reader_settings:readSetting("textviewer_text_types")
    local settings = text_types and text_types[self.text_type] or self.text_types[self.text_type]
    local font_size = self.text_font_size or settings.font_size
    local monospace = self.monospace_font
    if monospace == nil then monospace = settings.monospace_font end
    local face = Font:getFace(monospace and "smallinfont" or "x_smallinfofont", font_size)
    local padding = 2 * (self.text_padding + self.text_margin)
    local measure = TextBoxWidget:new{
        text = text,
        face = face,
        width = self.width - padding - ScrollTextWidget.scroll_bar_width - ScrollTextWidget.text_scroll_span,
        auto_para_direction = self.auto_para_direction,
        para_direction_rtl = self.para_direction_rtl,
        for_measurement_only = true,
    }
    local text_height = measure:getAllLineCount() * measure:getLineHeight()
    measure:free()
    local title = TitleBar:new{
        width = self.width, align = "left", with_bottom_line = true,
        title = self.title, title_multilines = self.title_multilines,
        left_icon = self.show_menu and "appbar.menu",
        close_callback = function() end,
    }
    local dock = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = self.buttons_table, zero_sep = true,
    }
    local height = text_height + padding + title:getHeight() + dock:getSize().h
    title:free()
    dock:free()
    return math.min(maximum, height)
end

function TranslationView:init(reinit)
    if not reinit and self.context.word then
        self:refreshVocabularyAction()
    end
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local full_height = self.height
    local preview_padding = self.text_padding + self.text_margin
    local preview_width = self.width - 2 * preview_padding
    local preview = Quote.preview(self.context.original, preview_width, 2)
    local tight = full_height < Layout.target() * 5
    self.original_truncated = tight or preview.line_with_ellipsis ~= nil
    local heading = Quote.heading(_("Original text"))
    local icon_size = heading:getSize().h
    if self.original_truncated then
        local text_width = preview_width - icon_size - Size.padding.small
        heading:setMaxWidth(text_width)
        preview:free()
        preview = not tight and Quote.preview(self.context.original, text_width, 1)
    end
    local group = VerticalGroup:new{ align = "left", heading }
    if preview then
        group[#group + 1] = VerticalSpan:new{ width = Size.padding.small }
        group[#group + 1] = preview
    end
    local panel = group
    local padding_vertical = Size.padding.default
    if self.original_truncated then
        local height = group:getSize().h
        local chevron = RightContainer:new{
            dimen = { w = preview_width, h = height },
            IconWidget:new{
                icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
                width = icon_size,
                height = icon_size,
                alpha = true,
            },
        }
        panel = OverlapGroup:new{ group, chevron }
        padding_vertical = math.max(padding_vertical, math.ceil((Layout.target() - height) / 2))
    end
    local original = FrameContainer:new{
        bordersize = 0,
        padding = preview_padding,
        padding_top = padding_vertical,
        padding_bottom = padding_vertical,
        background = Quote.background,
        panel,
    }
    self.original_preview = original
    if reinit and self.frame then self.frame:free() end
    self.buttons_table = self:makeDockRows()
    local text = self.text
    self.text = self.display_text or text
    self.height = self:fitHeight(self.text, full_height - original:getSize().h)
    TextViewer.init(self, reinit)
    Layout.fitTitleMenuTarget(self.titlebar)
    self.text = text
    self.height = full_height
    local contents = self.frame[1]
    table.insert(contents, 2, original)
    contents:resetLayout()

    local scroll_callback = self.scroll_text_w.scroll_callback
    self.scroll_text_w.scroll_callback = function(low, high)
        scroll_callback(low, high)
        self:clearTranslationSelection()
    end

    local hold_start = self.ges_events and self.ges_events.HoldStartText
    if hold_start then
        local rate = G_reader_settings:readSetting("hold_pan_rate") or (Screen.low_pan_rate and 5.0 or 30.0)
        self.ges_events.HoldPanText = { GestureRange:new{
            ges = "hold_pan", range = hold_start[1].range, rate = rate,
        } }
        self.scroll_text_w.text_widget.highlight_text_selection = true
    end
end

function TranslationView:reinit()
    self:closeChild()
    -- Font changes rebuild the text widget; an obsolete selection has no geometry.
    self.selected_translation = nil
    return TextViewer.reinit(self)
end

function TranslationView:onCloseWidget()
    self:closeChild()
    local live_reader = readSource(self.context)
    local highlight = sourceSelection(self.context, live_reader)
    if highlight and not highlight.highlight_dialog then highlight:clear() end
    return TextViewer.onCloseWidget(self)
end

local function captureSource(text, from_highlight, index)
    local reader = require("apps/reader/readerui").instance
    local highlight = from_highlight and reader and reader.highlight
    local selection = highlight and highlight.selected_text
    local context = {
        original = text,
        word = sourceWord(text),
        reader = reader,
        document = reader and reader.document,
        from_book = from_highlight or index ~= nil,
        selection = selection,
        annotation_index = index,
        annotation = index and reader and reader.annotation.annotations[index],
    }
    return context
end

local function hideSourceMenu(context)
    local highlight = sourceSelection(context, readSource(context))
    if highlight and highlight.highlight_dialog then
        highlight:onClose(true)
        highlight.clear_id = nil
    end
end

local function formatTranslation(result)
    if type(result) ~= "table" or type(result[1]) ~= "table" then return end
    local translated, romanized, details, headings = {}, {}, {}, {}
    local function addHeading(label)
        if #details > 0 then details[#details + 1] = "" end
        details[#details + 1] = label
        headings[#headings + 1] = #details
    end
    for _, part in ipairs(result[1]) do
        if type(part) == "table" then
            if type(part[1]) == "string" then translated[#translated + 1] = part[1] end
            if type(part[4]) == "string" then romanized[#romanized + 1] = part[4] end
        end
    end
    if #translated == 0 then return end
    if #romanized > 0 then
        addHeading(_("Romanization"))
        details[#details + 1] = table.concat(romanized, " ")
    end
    if type(result[6]) == "table" and #result[6] > 0 then
        addHeading(_("Alternate translations:"))
        for _, entry in ipairs(result[6]) do
            if type(entry) == "table" and type(entry[3]) == "table" then
                if type(entry[1]) == "string" then details[#details + 1] = entry[1] end
                for _, alternate in ipairs(entry[3]) do
                    if type(alternate) == "table" and type(alternate[1]) == "string" then
                        details[#details + 1] = "• " .. alternate[1]
                    end
                end
            end
        end
    end
    if type(result[13]) == "table" and #result[13] > 0 then
        addHeading(_("Definition:"))
        for _, entry in ipairs(result[13]) do
            if type(entry) == "table" and type(entry[2]) == "table" then
                if type(entry[1]) == "string" then details[#details + 1] = entry[1] end
                for _, definition in ipairs(entry[2]) do
                    if type(definition) == "table" and type(definition[1]) == "string" then
                        details[#details + 1] = "• " .. definition[1]
                    end
                end
            end
        end
    end
    local translation = table.concat(translated, " ")
    if not translation:find("%S") then return end
    local plain_details = table.concat(details, "\n")
    local display_text
    local plaintext = translation .. plain_details
    local function bold(text)
        return TextBoxWidget.PTF_BOLD_START .. text .. TextBoxWidget.PTF_BOLD_END
    end
    if not plaintext:find(TextBoxWidget.PTF_BOLD_START, 1, true)
            and not plaintext:find(TextBoxWidget.PTF_BOLD_END, 1, true) then
        local main_text = translation
        if #translation <= 96 and not translation:find("\n", 1, true) then
            main_text = bold(translation)
        end
        for _, index in ipairs(headings) do
            details[index] = bold(details[index])
        end
        display_text = TextBoxWidget.PTF_HEADER .. main_text
        if #details > 0 then display_text = display_text .. "\n\n" .. table.concat(details, "\n") end
    end
    return translation, plain_details, display_text
end

local function showDetailed(translator, context, source_lang, target_lang)
    hideSourceMenu(context)
    target_lang = target_lang or translator:getTargetLanguage()
    source_lang = source_lang or translator:getSourceLanguage()
    local completed, result = Trapper:dismissableRunInSubprocess(function()
        return translator:loadPage(context.original, target_lang, source_lang)
    end, _("Querying translation service…"))
    local reader = readSource(context)
    if context.from_book and not reader then return end
    local translated, details, display_text
    if completed then translated, details, display_text = formatTranslation(result) end
    if not translated then
        local highlight = sourceSelection(context, reader)
        if highlight then highlight:onClose() end
        UIManager:show(InfoMessage:new{ text = completed and _("Translation failed.") or _("Translation interrupted.") })
        return
    end

    context.translation = translated
    context.details = details
    local detected_language = type(result[3]) == "string" and result[3] or source_lang
    local direction = T(_("%1 → %2"),
        translator:getLanguageName(detected_language, "?"),
        translator:getLanguageName(target_lang, "?"))
    Windows.show(reader, TranslationView:new{
        title = T(_("Translation · %1"), direction),
        title_multilines = true,
        text = details == "" and translated or translated .. "\n\n" .. details,
        display_text = display_text,
        text_type = "lookup",
        height = math.floor(Screen:getHeight() * 0.9),
        context = context,
        add_default_buttons = false,
    })
end

local original_show = Translator.showTranslation
function Translator:showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_show(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    local context = captureSource(text, from_highlight, index)
    local started = false
    local function run()
        started = true
        if context.from_book and not readSource(context) then return end
        Trapper:wrap(function() showDetailed(self, context, source_lang, target_lang) end)
    end
    if not require("ui/network/manager"):willRerunWhenOnline(run) then
        run()
    elseif not started then
        -- The Wi-Fi prompt can be cancelled without ever calling run.
        local highlight = sourceSelection(context, readSource(context))
        if highlight then
            context.detached_selection = true
            highlight:onClose()
        end
    end
end

local original_detailed = Translator._showTranslation
function Translator:_showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_detailed(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    return showDetailed(self, captureSource(text, from_highlight, index), source_lang, target_lang)
end
