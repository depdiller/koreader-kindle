local logger = require("logger")
logger.info("Applying tidy dictionary patch")

local DictQuickLookup = require("ui/widget/dictquicklookup")
local ReaderDictionary = require("apps/reader/modules/readerdictionary")
local ButtonTable = require("ui/widget/buttontable")
local RenderText = require("ui/rendertext")
local Blitbuffer = require("ffi/blitbuffer")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local BD = require("ui/bidi")
local Size = require("ui/size")
local Font = require("ui/font")
local Geom = require("ui/geometry")
local util = require("util")
local TextWidget = require("ui/widget/textwidget")
local IconWidget = require("ui/widget/iconwidget")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local saveVocabularySelection = package.loaded.vocab_selection
local _ = require("gettext")
local T = require("ffi/util").template

local REMOVE_BUTTON_IDS = {
    highlight = true,
    wikipedia = true,
    search = true,
    close = true,
}

function DictQuickLookup:adjustLookupEditButtonSpec(spec)
    if self.is_wiki or self.is_wiki_fullpage or not Device:isTouchDevice() then return end
    local target = Layout.target()
    local outer_inset = Size.padding.small
    local extra_width = math.max(0, target - spec.width)
    -- Account for the count's trailing whitespace when balancing the two visible gaps.
    spec.padding_left = math.max(spec.padding, Layout.dictionaryEditInset(spec.width))
    spec.padding_right = math.max(spec.padding, extra_width - spec.padding_left)
    spec.padding_bottom = math.max(spec.padding, target - spec.height)
    local close = self.dict_title.right_button
    -- TitleBar allows Close to extend below its painted row. Gesture ranges include the far edge.
    local clearance = close and close:getSize().h - self.dict_title:getHeight() + 1
    -- Use the outer margin for the touch target while keeping the word aligned with the definition.
    return clearance, outer_inset, math.max(1, Size.padding.large - math.floor(spec.padding_bottom / 2))
end

local function menuViewport(frame)
    local inset = Layout.frameClearance() - Size.padding.small
    return { x = frame.x + inset, y = 0, w = frame.w - 2 * inset, h = Screen:getHeight() }
end

local function showAssistantActions(dict, actions)
    if dict._assistant_actions_menu then return end
    local trigger = dict.button_table:getButtonById("koa_dictionary_more")
    local frame = dict.dict_frame.dimen
    local menu
    local buttons = {}
    for _, action in ipairs(actions) do
        buttons[#buttons + 1] = {
            id = action.id,
            text = action.text,
            callback = function()
                menu:onClose()
                action.callback()
            end,
        }
    end
    local max_width = math.min(Screen:scaleBySize(356), frame.w - 2 * Layout.frameClearance())
    local rows, width = require("koassistant_ui.action_grid").layout(buttons, max_width)
    menu = ButtonDialog:new{
        width = width,
        buttons = rows,
        onCloseWidget = function(closing)
            dict.menu_opened[closing] = nil
            return ButtonDialog.onCloseWidget(closing)
        end,
    }
    Layout.attach(menu, trigger.dimen, {
        prefer_down = true,
        parents = { dict.button_table.dimen },
        viewport = menuViewport(frame),
    }, dict)
    dict.menu_opened[menu] = true
    Windows.show(dict, menu, "_assistant_actions_menu")
end

local function compactDictButtons(dict, buttons, width)
    local result, toolbar, actions = {}, {}, {}
    local prev, next, vocab
    for _, row in ipairs(buttons) do
        local remaining = {}
        for _, button in ipairs(row) do
            if button.id == "prev_dict" then
                prev = button
            elseif button.id == "next_dict" then
                next = button
            elseif button.id == "vocabulary" then
                vocab = button
            elseif button.compact_label then
                button.text = button.compact_label
                button.font_bold = false
                actions[#actions + 1] = button
            elseif not REMOVE_BUTTON_IDS[button.id] then
                remaining[#remaining + 1] = button
            end
        end
        if #remaining > 0 then result[#result + 1] = remaining end
    end

    local target = Layout.target()
    local height = target - 2 * Size.padding.buttontable
    local navigable = #dict.results > 1 and prev and next
    local label_padding = Size.padding.button + Size.margin.default
    local function add(button)
        if not button then return end
        button.height = height
        button.font_size = button.font_size or 18
        button.font_bold = button.font_bold == true
        toolbar[#toolbar + 1] = button
    end

    local function labelWidth(text, bold)
        local label = TextWidget:new{ text = text, face = Font:getFace("cfont", 18), bold = bold }
        local width = label:getSize().w
        label:free()
        return width
    end

    local assistant = Layout.actionOrMenu(actions, Layout.compactTrigger{
        id = "koa_dictionary_more",
        text = _("AI…"),
        font_size = 18,
        callback = function() showAssistantActions(dict, actions) end,
    })
    local direct_pair = not navigable and assistant and not assistant.compact_trigger
    if assistant then
        assistant.font_size = assistant.font_size or 18
        if direct_pair then assistant.label_padding = Size.padding.large end
        assistant.width = math.min(Layout.measure(assistant, target), width)
    end
    local navigation_width = navigable and 2 * (target + Size.line.medium) or 0
    local assistant_width = assistant and assistant.width + Size.line.medium or 0
    local vocab_width
    if vocab then
        vocab.font_bold = true
        -- Reserve room for both labels so saving a word cannot move the adjacent actions.
        local vocab_label_width = labelWidth(_("Add to Vocabulary"), true)
        vocab_width = math.max(target, vocab_label_width + 2 * label_padding)
        if navigation_width + vocab_width + assistant_width > width then
            add(vocab)
            result[#result + 1] = toolbar
            toolbar = {}
            vocab = nil
        end
    end

    if assistant and navigation_width + assistant.width > width then
        add(assistant)
        result[#result + 1] = toolbar
        toolbar = {}
        assistant = nil
    end
    if direct_pair and vocab and assistant then
        -- Center both labels in equal cells. Reserve extra width for a long localized label if needed.
        local available = width - Size.line.medium
        vocab.width = math.max(vocab_width, math.min(math.floor(available / 2), available - assistant.width))
        assistant.width = available - vocab.width
    end
    if navigable then
        local mirrored = BD.mirroredUILayout()
        prev.text, next.text = nil, nil
        prev.icon = mirrored and "chevron.right" or "chevron.left"
        next.icon = mirrored and "chevron.left" or "chevron.right"
        prev.width, next.width = target, target
        if assistant then
            -- Fill the visible cells with their buttons so the dividers and tap targets agree.
            local available = width - navigation_width
            if vocab then
                available = available - Size.line.medium
                local extra = math.floor((available - vocab_width - assistant.width) / 2)
                vocab.width = vocab_width + extra
                available = available - vocab.width
            end
            assistant.width = available
        end
        add(prev)
    end
    add(vocab)
    add(assistant)
    if navigable then add(next) end
    if #toolbar > 0 then result[#result + 1] = toolbar end
    return result
end

local orig_ButtonTable_init = ButtonTable.init
function ButtonTable:init()
    local owner = self.show_parent
    if self.zero_sep and getmetatable(owner) == DictQuickLookup and not owner.is_wiki
            and not owner.is_wiki_fullpage and Device:isTouchDevice() then
        self.buttons = compactDictButtons(owner, self.buttons, self.width)
    end
    orig_ButtonTable_init(self)
end

local function getBookSelection(popup)
    local highlight = popup.highlight
    local selection = popup._book_selection
    local document = popup._book_document
    if highlight and selection and document and popup.ui == require("apps/reader/readerui").instance
            and popup.ui.document == document and highlight == popup.ui.highlight
            and highlight.selected_text == selection then
        return selection
    end
end

local function clearBookSelection(popup)
    if getBookSelection(popup) then popup.highlight:clear() end
end

local orig_onClose = DictQuickLookup.onClose
function DictQuickLookup:onClose(keep_selection)
    -- Let the native Save and window handoff callbacks run before clearing.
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
    local selected_word = selection.text and util.trim(selection.text:gsub("%s+", " "))
    if selected_word and selected_word ~= "" then word = selected_word end
    local ok, entry = pcall(notes.capture, word, nil, reader, selection)
    if ok then return { entry = entry } end
    logger.warn("Dictionary: failed to capture Vocabulary source", entry)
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
    if self._vocabulary_status then self._vocabulary_status:free() end
    if self._vocabulary_chevron then self._vocabulary_chevron:free() end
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

function DictQuickLookup:updateVocabularyStatus(count)
    count = count or 0
    self._vocabulary_saved = count > 0
    local word, status = self.lookup_word_text, self._vocabulary_status
    if not word or not status then return end
    local changed = count ~= self._vocabulary_badge_count
    self._vocabulary_badge_count = count
    self._vocabulary_badge_visible = count > 0
    status:setText(count > 1 and T(_("%1 in Vocabulary"), count) or _("In Vocabulary"))
    local reserve = status:getSize().w + self._vocabulary_status_gap
        + self._vocabulary_chevron.width + Size.padding.small
    word:setMaxWidth(count > 0 and math.max(1, self._vocabulary_word_width - reserve) or self._vocabulary_word_width)
    if count == 0 then self._vocabulary_status_hit = nil end
    if changed and UIManager:isWidgetShown(self) then UIManager:setDirty(self, "ui", self.dict_frame[1][3].dimen) end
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
    if self.refreshVocabularyAction then self:refreshVocabularyAction() end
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

    local word = self.lookup_word_text
    local status = TextWidget:new{
        text = _("In Vocabulary"), face = Font:getFace("cfont", 15), fgcolor = Blitbuffer.COLOR_GRAY_6,
    }
    local icon_size = status.face.size
    local cap_height = RenderText:getGlyph(status.face, string.byte("H")).t
    local chevron = IconWidget:new{
        icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right",
        width = icon_size, height = icon_size, alpha = true,
    }
    self._vocabulary_status = status
    self._vocabulary_chevron = chevron
    local status_gap = Screen:scaleByDPI(11)
    self._vocabulary_status_gap = status_gap
    self._vocabulary_word_width = word.max_width
    local paintWord = word.paintTo
    word.paintTo = function(widget, bb, x, y)
        paintWord(widget, bb, x, y)
        if self._vocabulary_badge_visible then
            local mirrored = BD.mirroredUILayout()
            local status_size = status:getSize()
            local chevron_span = icon_size + Size.padding.small
            local badge_width = status_size.w + chevron_span
            local badge_x = mirrored and x - badge_width - status_gap or x + widget:getSize().w + status_gap
            local status_x = mirrored and badge_x + chevron_span or badge_x
            local chevron_x = mirrored and badge_x or status_x + status_size.w + Size.padding.small
            local word_ink = RenderText:sizeUtf8Text(0, nil, widget.face, (widget:getFittedText()), true, widget.bold)
            local status_ink = RenderText:sizeUtf8Text(0, nil, status.face, status.text)
            local word_center = widget:getBaseline() + (word_ink.y_bottom - word_ink.y_top) / 2
            local status_center = status:getBaseline() + (status_ink.y_bottom - status_ink.y_top) / 2
            local status_y = y + math.floor(word_center - status_center + 0.5)
            status:paintTo(bb, status_x, status_y)
            -- Center the chevron on the label's capitals so descenders do not pull it down.
            local chevron_y = status_y + math.floor(status:getBaseline() - (cap_height + icon_size) / 2 + 0.5)
            chevron:paintTo(bb, chevron_x, chevron_y)
            local heading = self.dict_frame[1][3].dimen
            local hit_width = math.max(badge_width, Layout.target())
            self._vocabulary_status_hit = Geom:new{
                x = mirrored and badge_x or badge_x + badge_width - hit_width,
                y = heading.y, w = hit_width, h = heading.h,
            }
        end
    end
    self:updateVocabularyStatus(self._vocabulary_card_count)

    local lookup_selection = hold_release.args
    local dict_self = self
    local book_highlight = self.highlight
    local function getBookSource()
        local selection = getBookSelection(dict_self)
        if selection and selection.pos0 and selection.pos1 then return selection end
    end
    local orig_onGesture = self.onGesture
    self.onGesture = function(inst, ev)
        if ev.ges ~= "hold_release" then return orig_onGesture(inst, ev) end
        inst._last_hold_pos = ev.pos
        local ok, handled = pcall(orig_onGesture, inst, ev)
        inst._last_hold_pos = nil
        if not ok then error(handled, 0) end
        return handled
    end

    hold_release.args = function(text, hold_duration)
        local hold_pos = dict_self._last_hold_pos
        dict_self._last_hold_pos = nil
        if not hold_pos then return lookup_selection(text, hold_duration) end

        if dict_self._definition_popup then
            dict_self._definition_popup.keep_selection = true
            UIManager:close(dict_self._definition_popup)
        end
        text = util.cleanupSelectedText(text)
        if text == "" then return dict_self:clearDictionaryHighlight() end
        local text_w = definitionText(dict_self)

        local ui = dict_self.ui

        local can_add_note = book_highlight and book_highlight.saveBookNote
        local popup
        local actions = {}
        if can_add_note and getBookSource() then
            actions[#actions + 1] = {
                id = "book_note",
                text = _("Add to book note…"),
                callback = function()
                    UIManager:close(popup)
                    local selection = getBookSource()
                    if not selection then return end
                    local index = can_add_note(book_highlight, selection, true)
                    if index then book_highlight:editNote(index, true, text) end
                end,
            }
        end
        if Device:hasClipboard() then
            actions[#actions + 1] = {
                id = "copy_selection",
                text = _("Copy selection"),
                callback = function()
                    UIManager:close(popup)
                    Device.input.setClipboardText(text)
                    UIManager:show(Notification:new{ text = _("Copied to clipboard.") })
                end,
            }
        end
        actions[#actions + 1] = {
            id = "lookup_selection",
            text = _("Dictionary"),
            callback = function()
                -- The nested Dictionary clears its parent's selection when it closes.
                popup.keep_selection = true
                UIManager:close(popup)
                lookup_selection(text, 0)
            end,
        }
        local provenance = dict_self.vocabulary_lookup_context
        local entry = provenance and provenance.entry
        local word = entry and entry.word or dict_self.word
        local article = dict_self.results[dict_self.dict_index]
        local definition_word = article and article.word or dict_self.lookupword or dict_self.word
        if saveVocabularySelection and word and word ~= "" then
            actions[#actions + 1] = {
                id = "save_definition",
                text = _("Save as definition"),
                callback = function()
                    saveVocabularySelection(word, text, ui, getBookSource(), {
                        entry = entry,
                        definition_kind = "dictionary",
                        definition_word = definition_word,
                        owner = popup,
                        on_saved = function()
                            UIManager:close(popup)
                            if dict_self.refreshVocabularyAction then dict_self:refreshVocabularyAction() end
                        end,
                    })
                end,
            }
        end
        local frame = dict_self.dict_frame.dimen
        local rows, width = Layout.selectionMenu(actions, math.min(Screen:scaleBySize(356), frame.w - 2 * Layout.frameClearance()))

        popup = ButtonDialog:new{
            width = width,
            buttons = rows,
            onCloseWidget = function(closing)
                if not closing.keep_selection and not Windows.isClosing(dict_self) then
                    dict_self:clearDictionaryHighlight()
                end
                return ButtonDialog.onCloseWidget(closing)
            end,
        }
        Layout.installWrappedLabels(popup)
        Layout.attach(popup, { x = hold_pos.x, y = hold_pos.y, w = 1, h = 1 }, {
            selection = Layout.textSelection(text_w),
            keep_selection_visible = true,
            protected = { dict_self.dict_title.dimen, dict_self.lookup_word_text.dimen, dict_self.button_table.dimen },
            viewport = menuViewport(frame),
        }, dict_self)
        Windows.show(dict_self, popup, "_definition_popup")
    end
end

logger.info("Tidy dictionary patch applied successfully")
