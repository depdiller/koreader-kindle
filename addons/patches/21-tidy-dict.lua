local logger = require("logger")
logger.info("Applying tidy dictionary patch")

local DictQuickLookup = require("ui/widget/dictquicklookup")
local ButtonTable = require("ui/widget/buttontable")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local BD = require("ui/bidi")
local Size = require("ui/size")
local saveVocabularySelection = package.loaded.vocab_selection
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

local REMOVE_BUTTON_IDS = {
    highlight = true,
    wikipedia = true,
    search = true,
    close = true,
}

local function showAssistantActions(dict, actions)
    local trigger = dict.button_table:getButtonById("koa_dictionary_more").dimen
    local frame = dict.dict_frame.dimen
    local gap = Size.margin.default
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
    local max_width = math.min(Screen:scaleBySize(356), frame.w - 2 * gap)
    local rows, width = require("koassistant_ui.action_grid").layout(buttons, max_width)
    menu = ButtonDialog:new{
        width = width,
        buttons = rows,
        anchor = function()
            -- Align trailing edges, keeping the menu inside the dictionary's horizontal bounds.
            local width = menu:getContentSize().w
            local x = BD.mirroredUILayout() and trigger.x or trigger.x + trigger.w - width
            x = math.max(frame.x + gap, math.min(x, frame.x + frame.w - gap - width))
            return { x = x, y = trigger.y - gap, w = width, h = trigger.h + 2 * gap }, true
        end,
        tap_close_callback = function()
            dict.menu_opened[menu] = nil
        end,
    }
    dict.menu_opened[menu] = true
    UIManager:show(menu)
end

local function compactDictButtons(dict, buttons)
    local result, toolbar, actions = {}, {}, {}
    local prev, next, vocab, ai
    for _, row in ipairs(buttons) do
        local remaining = {}
        for _, button in ipairs(row) do
            if button.id == "prev_dict" then
                prev = button
            elseif button.id == "next_dict" then
                next = button
            elseif button.id == "vocabulary" then
                vocab = button
                vocab.text = nil
                vocab.icon = "hl.vocab"
                vocab.icon_width = ICON_SIZE
                vocab.icon_height = ICON_SIZE
            elseif button.compact_label then
                button.text = button.compact_label
                button.font_bold = false
                if button.id == "koa_dictionary_dictionary" then
                    ai = button
                else
                    actions[#actions + 1] = button
                end
            elseif not REMOVE_BUTTON_IDS[button.id] then
                remaining[#remaining + 1] = button
            end
        end
        if #remaining > 0 then result[#result + 1] = remaining end
    end

    local has_multiple_results = #dict.results > 1
    if has_multiple_results then toolbar[#toolbar + 1] = prev end
    if vocab then toolbar[#toolbar + 1] = vocab end
    if ai then toolbar[#toolbar + 1] = ai end
    if #actions > 0 then
        toolbar[#toolbar + 1] = {
            id = "koa_dictionary_more",
            text = ai and "…" or _("AI actions"),
            hold_callback = function()
                UIManager:show(Notification:new{ text = _("KOAssistant actions") })
            end,
            callback = function()
                showAssistantActions(dict, actions)
            end,
        }
    end
    if has_multiple_results then toolbar[#toolbar + 1] = next end
    if #toolbar > 0 then result[#result + 1] = toolbar end
    return result
end

local orig_ButtonTable_init = ButtonTable.init
function ButtonTable:init()
    local owner = self.show_parent
    if self.zero_sep and getmetatable(owner) == DictQuickLookup and not owner.is_wiki
            and not owner.is_wiki_fullpage and Device:isTouchDevice() then
        self.buttons = compactDictButtons(owner, self.buttons)
    end
    return orig_ButtonTable_init(self)
end

local orig_onCloseWidget = DictQuickLookup.onCloseWidget
function DictQuickLookup:onCloseWidget()
    if self._definition_popup then UIManager:close(self._definition_popup) end
    return orig_onCloseWidget(self)
end

local orig_init = DictQuickLookup.init
function DictQuickLookup:init()
    orig_init(self)

    local hold_release = self.ges_events and self.ges_events.HoldReleaseText
    if self.is_wiki or self.is_wiki_fullpage or not hold_release then return end

    local lookup_selection = hold_release.args
    local dict_self = self
    local book_highlight = self.highlight
    local book_selection = book_highlight and book_highlight.selected_text
    local book_document = self.ui and self.ui.document
    local function getBookSelection()
        if book_highlight and book_document and dict_self.ui.document == book_document
                and book_highlight == dict_self.ui.highlight
                and book_highlight.selected_text == book_selection then
            return book_selection
        end
    end
    local orig_onGesture = self.onGesture
    self.onGesture = function(inst, ev)
        if ev.ges == "hold_release" and ev.pos then
            inst._last_hold_pos = { x = ev.pos.x, y = ev.pos.y }
        end
        return orig_onGesture(inst, ev)
    end

    hold_release.args = function(text, hold_duration)
        local hold_pos = dict_self._last_hold_pos
        dict_self._last_hold_pos = nil
        if not hold_pos then return lookup_selection(text, hold_duration) end

        local text_w = dict_self.stw_widget and dict_self.stw_widget.text_widget
                    or dict_self.shw_widget and dict_self.shw_widget.htmlbox_widget

        local ui = dict_self.ui

        local can_add_note = book_highlight and book_highlight.saveHighlightFormatted
        local popup
        local actions = {
            {
                icon = "hl.add-note",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                enabled = can_add_note ~= nil and getBookSelection() ~= nil,
                callback = function()
                    UIManager:close(popup)
                    dict_self:clearDictionaryHighlight()
                    if not can_add_note or not getBookSelection() then return end
                    local index = can_add_note(book_highlight, true, "none", nil)
                    if index then
                        book_highlight:editNote(index, true, text)
                    end
                end,
            },
            {
                icon = "hl.copy",
                enabled = Device:hasClipboard(),
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    UIManager:close(popup)
                    Device.input.setClipboardText(text)
                    dict_self:clearDictionaryHighlight()
                    UIManager:show(Notification:new{
                        text = _("Copied to clipboard."),
                    })
                end,
            },
            {
                icon = "hl.dict",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    UIManager:close(popup)
                    lookup_selection(text, 0)
                end,
            },
            {
                icon = "hl.vocab",
                icon_width = ICON_SIZE,
                icon_height = ICON_SIZE,
                callback = function()
                    UIManager:close(popup)
                    local word = dict_self.word or dict_self.lookupword
                    if not word or word == "" then word = text end
                    saveVocabularySelection(word, text, ui, getBookSelection(), not can_add_note)
                    dict_self:clearDictionaryHighlight()
                end,
            },
        }
        local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
        local inset = 2 * (Size.border.window + Size.padding.button)
        local separator = Size.line.medium
        local screen_w, screen_h = Screen:getWidth(), Screen:getHeight()
        local columns = math.max(1, math.min(#actions, math.floor((screen_w - inset + separator) / (target + separator))))
        local width = math.min(screen_w, math.max(math.floor(math.min(screen_w, screen_h) * 0.4),
            columns * target + (columns - 1) * separator + inset))
        local rows = {}
        for i, action in ipairs(actions) do
            action.height = math.max(ICON_SIZE, target - 2 * Size.padding.buttontable)
            local row = math.ceil(i / columns)
            rows[row] = rows[row] or {}
            table.insert(rows[row], action)
        end

        local top, bottom
        for _, rect in ipairs(text_w and text_w.highlight_rects or {}) do
            local y = text_w.dimen.y + rect.y
            top = math.min(top or y, y)
            bottom = math.max(bottom or y + rect.h, y + rect.h)
        end
        local gap = Size.margin.small
        local anchor_top = math.max(0, (top or hold_pos.y) - gap)
        local anchor_bottom = math.min(screen_h, (bottom or hold_pos.y) + gap)

        popup = ButtonDialog:new{
            width = width,
            buttons = rows,
            anchor = function()
                local content = popup:getContentSize()
                local x = math.floor(hold_pos.x - content.w / 2)
                local frame = dict_self.dict_frame.dimen
                if content.w + 2 * gap <= frame.w then
                    x = math.max(frame.x + gap, math.min(x, frame.x + frame.w - gap - content.w))
                end
                return { x = x, y = anchor_top, w = content.w, h = anchor_bottom - anchor_top }
            end,
            tap_close_callback = function()
                dict_self:clearDictionaryHighlight()
            end,
            onCloseWidget = function(closing)
                dict_self._definition_popup = nil
                return ButtonDialog.onCloseWidget(closing)
            end,
        }
        dict_self._definition_popup = popup
        UIManager:show(popup)
    end
end

logger.info("Tidy dictionary patch applied successfully")
