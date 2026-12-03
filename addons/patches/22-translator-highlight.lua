local BD = require("ui/bidi")
local Blitbuffer = require("ffi/blitbuffer")
local Translator = require("ui/translator")
local TextViewer = require("ui/widget/textviewer")
local TitleBar = require("ui/widget/titlebar")
local Geom = require("ui/geometry")
local LineWidget = require("ui/widget/linewidget")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
local ScrollTextWidget = require("ui/widget/scrolltextwidget")
local ButtonTable = require("ui/widget/buttontable")
local ButtonDialog = require("ui/widget/buttondialog")
local FrameContainer = require("ui/widget/container/framecontainer")
local VerticalGroup = require("ui/widget/verticalgroup")
local GestureRange = require("ui/gesturerange")
local UIManager = require("ui/uimanager")
local InfoMessage = require("ui/widget/infomessage")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local Device = require("device")
local Font = require("ui/font")
local Size = require("ui/size")
local Trapper = require("ui/trapper")
local T = require("ffi/util").template
local util = require("util")
local _ = require("gettext")
local Layout = require("kindle_action_layout")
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

local function sourceAnnotation(context, reader)
    local index = context.annotation_index
    if reader and index and context.annotation
            and reader.annotation.annotations[index] == context.annotation then
        return index
    end
end

local function copy(text)
    Device.input.setClipboardText(text)
    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
end

local function copyButton(id, label, callback)
    return {
        id = id,
        icon = "hl.copy",
        label = label,
        hold_callback = function() UIManager:show(InfoMessage:new{ text = label }) end,
        callback = callback,
    }
end

local TranslationView = TextViewer:extend{}

function TranslationView:closeChild()
    local child = self.child
    self.child = nil
    if child then UIManager:close(child) end
end

function TranslationView:showChild(child)
    self:closeChild()
    self.child = child
    local onCloseWidget = child.onCloseWidget
    child.onCloseWidget = function(widget)
        if self.child == widget then self.child = nil end
        return onCloseWidget(widget)
    end
    UIManager:show(child)
end

function TranslationView:showOriginal()
    local browser = TextViewer:new{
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
    local highlight = not context.annotation_index and sourceSelection(context, reader)
    if highlight and highlight.saveHighlightFormatted then
        index = highlight:saveHighlightFormatted(true, "none", nil)
        if index then
            -- Creating the note can extend the active highlight to its sentence.
            context.selection = highlight.selected_text
            highlight:editNote(index, true, text)
        end
    end
end

function TranslationView:showActions(actions, anchor)
    local menu
    local rows = {}
    local height = Layout.target() - 2 * Size.padding.buttontable
    for _, action in ipairs(actions) do
        table.insert(rows, {{ text = action.text or action.label, height = height, font_size = 18,
            font_bold = false, align = "left",
            callback = function()
                UIManager:close(menu)
                action.callback()
            end,
        }})
    end
    local gap = Size.margin.default
    menu = ButtonDialog:new{
        width = math.min(self.width - 2 * gap, Screen:scaleBySize(340)),
        shrink_unneeded_width = true,
        buttons = rows,
        anchor = function()
            local frame = self.frame.dimen
            local width = menu:getContentSize().w
            local left = BD.mirroredUILayout() and anchor.x or anchor.x + anchor.w - width
            left = math.max(frame.x + gap, math.min(left, frame.x + frame.w - width - gap))
            return { x = left, y = anchor.y - gap, w = width, h = anchor.h + 2 * gap }
        end,
    }
    self:showChild(menu)
end

function TranslationView:makeDockRow()
    local context = self.context
    local note
    local reader = readSource(context)
    local highlight = sourceSelection(context, reader)
    if sourceAnnotation(context, reader)
            or (not context.annotation_index and highlight and highlight.saveHighlightFormatted) then
        note = {
            id = "book_note",
            text = _("Add to book note…"),
            callback = function() self:addBookNote(self.selected_translation or context.translation) end,
        }
    end

    local actions, extras = {}, {}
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
                    local source = sourceSelection(context, live_reader) and context.selection
                        or (sourceAnnotation(context, live_reader) and context.annotation)
                    saveVocabularySelection(context.word, selected, live_reader, source, {
                        on_saved = function() self:clearTranslationSelection() end,
                    })
                end,
            }
        end
        if reader and reader.dictionary then
            extras[#extras + 1] = {
                text = _("Dictionary"),
                callback = function()
                    self:clearTranslationSelection()
                    local live_reader = readSource(context)
                    if live_reader then live_reader:handleEvent(Event:new("LookupWord", selected)) end
                end,
            }
        end
        if note then extras[#extras + 1] = note end
        extras[#extras + 1] = {
            text = _("Cancel selection"), callback = function() self:clearTranslationSelection() end,
        }
    else
        if Device:hasClipboard() then
            actions[#actions + 1] = copyButton("copy_translation", _("Copy translation"), function()
                copy(context.translation)
            end)
            extras[#extras + 1] = { text = _("Copy original"), callback = function() copy(context.original) end }
            extras[#extras + 1] = {
                text = _("Copy original and translation"),
                callback = function() copy(context.original .. "\n\n" .. context.translation) end,
            }
            if context.details ~= "" then
                extras[#extras + 1] = {
                    text = _("Copy all with details"),
                    callback = function() copy(context.original .. "\n\n" .. self.text) end,
                }
            end
        end
        if note then actions[#actions + 1] = note end
    end

    local more = {
        id = "translation_actions", text = _("More…"),
        callback = function()
            self:showActions(extras, self.button_table:getButtonById("translation_actions").dimen)
        end,
    }
    if #extras > 0 then actions[#actions + 1] = more end
    if #actions == 0 then
        actions[1] = { text = _("Close"), callback = function() self:onClose() end }
    end
    local width = self.width - 2 * self.button_padding
    for _, action in ipairs(actions) do
        action.font_size = 18
        action.font_bold = false
    end
    while #actions > 1 and not Layout.fit(actions, width) do
        if actions[#actions] ~= more then actions[#actions + 1] = more end
        table.insert(extras, 1, table.remove(actions, #actions - 1))
    end
    Layout.fit(actions, width)
    local height = Layout.target() - 2 * Size.padding.buttontable
    for _, action in ipairs(actions) do action.height = height end
    return actions
end

function TranslationView:updateDock()
    local group = self.frame[1]
    local dock = group[#group]
    local buttons = ButtonTable:new{
        width = self.width - 2 * self.button_padding,
        buttons = { self:makeDockRow() },
        zero_sep = true,
        show_parent = self,
    }
    self.button_table:free()
    self.button_table = buttons
    dock[1] = buttons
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
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local full_height = self.height
    local preview_padding = self.text_padding + self.text_margin
    local preview_width = self.width - 2 * preview_padding
    local face = Font:getFace("x_smallinfofont", 17)
    local source_color = Blitbuffer.COLOR_GRAY_3
    local source_bg = Blitbuffer.COLOR_GRAY_E
    local preview = TextBoxWidget:new{
        text = self.context.original,
        face = face,
        fgcolor = source_color,
        bgcolor = source_bg,
        width = preview_width,
        height = math.floor(face.size * 1.3 + 0.5) * 2,
        height_adjust = true,
        height_overflow_show_ellipsis = true,
        auto_para_direction = true,
        alignment = "left",
    }
    local show_button = preview.line_with_ellipsis ~= nil
    local group = VerticalGroup:new{ align = "left" }
    if full_height >= Layout.target() * 5 then
        group[#group + 1] = TextWidget:new{ text = _("Original text"), fgcolor = source_color, face = face }
        group[#group + 1] = preview
    else
        preview:free()
        show_button = true
    end
    if show_button then
        group[#group + 1] = ButtonTable:new{
            width = preview_width,
            buttons = {{
                { text = _("Read full original…"), align = "left", font_size = 18, font_bold = false,
                    height = Layout.target() - 2 * Size.padding.buttontable,
                    callback = function() self:showOriginal() end },
            }},
        }
    end
    local original = FrameContainer:new{
        bordersize = 0,
        padding = preview_padding,
        padding_top = Size.padding.default,
        padding_bottom = Size.padding.default,
        background = source_bg,
        group,
    }
    local source_section = VerticalGroup:new{
        LineWidget:new{
            dimen = Geom:new{ w = self.width, h = Size.line.medium },
            background = Blitbuffer.COLOR_GRAY,
        },
        original,
    }
    self.original_preview = original
    if reinit and self.frame then self.frame:free() end
    self.buttons_table = { self:makeDockRow() }
    local text = self.text
    self.text = self.display_text or text
    self.height = self:fitHeight(self.text, full_height - source_section:getSize().h)
    TextViewer.init(self, reinit)
    self.text = text
    self.height = full_height
    local contents = self.frame[1]
    table.insert(contents, #contents, source_section)
    self.frame[1]:resetLayout()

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
    if selection and not (selection.pos0 and selection.pos1) then selection = nil end
    local context = {
        original = text,
        word = sourceWord(text),
        reader = reader,
        document = reader and reader.document,
        selection = selection,
        annotation_index = index,
        annotation = index and reader and reader.annotation.annotations[index],
    }
    return context
end

local function hideSourceMenu(context)
    local highlight = sourceSelection(context, readSource(context))
    if highlight and highlight.highlight_dialog then
        context.restore_menu = true
        highlight:onClose(true)
        highlight.clear_id = nil
    end
end

local function restoreSource(context)
    local highlight = sourceSelection(context, readSource(context))
    if highlight and context.restore_menu and not highlight.highlight_dialog then
        highlight:onShowHighlightMenu(context.annotation_index)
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
    local translated, details, display_text
    if completed then translated, details, display_text = formatTranslation(result) end
    if not translated then
        restoreSource(context)
        UIManager:show(InfoMessage:new{ text = completed and _("Translation failed.") or _("Translation interrupted.") })
        return
    end

    context.translation = translated
    context.details = details
    local direction = T(_("%1 → %2"),
        translator:getLanguageName(result[3] or source_lang, "?"),
        translator:getLanguageName(target_lang, "?"))
    UIManager:show(TranslationView:new{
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
    local function run()
        Trapper:wrap(function() showDetailed(self, context, source_lang, target_lang) end)
    end
    if not require("ui/network/manager"):willRerunWhenOnline(run) then run() end
end

local original_detailed = Translator._showTranslation
function Translator:_showTranslation(text, detailed_view, source_lang, target_lang, from_highlight, index)
    if not detailed_view then
        return original_detailed(self, text, detailed_view, source_lang, target_lang, from_highlight, index)
    end
    return showDetailed(self, captureSource(text, from_highlight, index), source_lang, target_lang)
end
