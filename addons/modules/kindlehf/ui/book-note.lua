local Screen = require("device").screen
local Size = require("ui/size")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local _ = require("gettext")
local ButtonTable = require("ui/widget/buttontable")
local ConfirmBox = require("ui/widget/confirmbox")
local FrameContainer = require("ui/widget/container/framecontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

local Layout = require("kindle_action_layout")
local Quote = require("kindle_quote_style")
local Windows = require("kindle_dialog_ownership")

local function closeBookPassage(owner)
    local passage = owner._book_passage_view
    if passage then
        passage.keep_keyboard_hidden = true
        Windows.close(passage)
    end
end

local function showBookPassage(passage, owner)
    if owner._book_passage_view then return end
    local keyboard = owner.isKeyboardVisible and owner:isKeyboardVisible()
    if keyboard then owner:onCloseKeyboard() end
    local viewer = Quote.viewer:new{
        title = owner.book_title and owner.book_title ~= "" and owner.book_title or _("Book passage"),
        text = passage,
        alignment = "left",
        auto_para_direction = true,
    }
    function viewer:onCloseWidget()
        if keyboard and not self.keep_keyboard_hidden and not Windows.isClosing(owner)
                and UIManager:isWidgetShown(owner) then
            owner:onShowKeyboard()
        end
        return Quote.viewer.onCloseWidget(self)
    end
    Windows.show(owner, viewer, "_book_passage_view")
end

local function closeNoteConfirmation(owner)
    Windows.close(owner._note_confirmation)
end

local function showNoteConfirmation(owner, opts)
    if owner._note_confirmation then return end
    local confirmed = opts.ok_callback
    opts.keep_dialog_open = true
    opts.ok_callback = function()
        closeNoteConfirmation(owner)
        confirmed()
    end
    Windows.confirm(owner, ConfirmBox:new(opts), "_note_confirmation")
end

local BookNoteViewer = TextViewer:extend{}

local function centerNoteActions(left, right, width)
    local left_width = Layout.equalColumnWidth(width, 2, 1)
    local right_width = Layout.equalColumnWidth(width, 2, 2)
    local target = Layout.target()
    if Layout.measure(left, target) <= left_width and Layout.measure(right, target) <= right_width then
        left.width, right.width = left_width, right_width
    end
end

function BookNoteViewer:primaryRow(actions)
    local edit, page = unpack(actions)
    local width = self.width - 2 * self.button_padding
    local previous, next_note
    if self.note_navigation then previous, next_note = unpack(self.note_navigation) end
    local row = { edit, page }
    if previous then
        row = page and { previous, edit, page, next_note } or { previous, edit, next_note }
    end
    edit.no_vertical_sep = page == nil
    self._note_overflow = nil
    if Layout.fit(row, width) then
        if page then
            edit.no_vertical_sep = false
            centerNoteActions(edit, page,
                previous and width - previous.width - next_note.width - 2 * Size.line.medium or width)
        end
        return row
    end

    self._note_overflow = page
    row = previous and { previous, edit, next_note } or { edit }
    if not Layout.fit(row, width) then
        local side_width = Layout.target()
        if previous then previous.width, next_note.width = side_width, side_width end
        edit.width = previous and width - 2 * (side_width + Size.line.medium) or width
        Layout.wrapLabel(edit, 2)
        Layout.styleToolbar(row)
    end
    return row
end

function BookNoteViewer:onShowMenu()
    if self.note_menu then return self.note_menu() end
    return TextViewer.onShowMenu(self)
end

function BookNoteViewer:paintTo(bb, x, y)
    if self.annotation_item and not self._sync_note and (self.text ~= self.annotation_item.note
            or self.book_passage ~= self.annotation_item.text or not self.annotation_index()) then
        -- Native dialogs can edit or remove the annotation while this viewer is behind them.
        -- Reconcile after painting so the active UIManager stack is not changed mid-refresh.
        self._sync_note = function()
            self._sync_note = nil
            if not UIManager:isWidgetShown(self) then return end
            local item = self.annotation_item
            if not self.annotation_index() or not item.note then
                self:onClose()
            else
                self.text, self.book_passage = item.note, item.text
                self.charlist = nil
                self:reinit()
            end
        end
        UIManager:nextTick(self._sync_note)
    end
    -- The stock highlight toolbar belongs over the book page. Keep the note's
    -- scroll and identity in the stack so dismissing it reveals the same note.
    if not self._highlight_menu then TextViewer.paintTo(self, bb, x, y) end
end

local function prepareButtons(self, preview, quote, inner_width)
    local rows = self._note_buttons or self.buttons_table
    self._note_buttons = rows
    self.buttons_table = rows
    local source
    local passage = self.book_passage
    if preview and preview.line_with_ellipsis then
        source = {
            text = _("Read full passage…"),
            id = "full_book_passage",
            height = Layout.buttonHeight(),
            font_bold = false,
            callback = function() showBookPassage(passage, self) end,
        }
    end
    if self.note_menu then
        self.buttons_table = { self:primaryRow(rows[1]) }
        self.passage_button_table = nil
        if source then
            source.align = "left"
            self.passage_button_table = ButtonTable:new{
                width = inner_width,
                buttons = { { source } },
            }
            quote[#quote + 1] = self.passage_button_table
        end
    elseif source then
        self.buttons_table = {}
        for i, row in ipairs(rows) do self.buttons_table[i] = row end
        if self.passage_replaces_close then
            -- Bookmark Details already has a Close button in the title bar.
            local actions = { rows[#rows][1], source }
            Layout.fit(actions, self.width - 2 * self.button_padding)
            self.buttons_table[#rows] = actions
        else
            self.buttons_table[#rows + 1] = { source }
        end
    end
end

function BookNoteViewer:init(reinit)
    local padding = Size.padding.large
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local width = self.width - 2 * padding
    local inset = Size.padding.default
    local inner_width = width - 2 * inset
    local passage = self.book_passage
    local preview = passage and passage ~= "" and Quote.preview(passage, inner_width, 2)
    local quote = preview and VerticalGroup:new{ align = "left", preview }
    local full_height = self.height or Screen:getHeight() - Screen:scaleBySize(30)
    prepareButtons(self, preview, quote, inner_width)
    local context = quote and FrameContainer:new{ bordersize = 0, padding = padding, Quote.panel(quote, inset) } or nil
    self.note_context = context
    self.height = full_height - (context and context:getSize().h or 0)
    TextViewer.init(self, reinit)
    if self.note_menu then
        Layout.fitTitleMenuTarget(self.titlebar)
        Layout.installWrappedLabels{ buttons = self.buttons_table, buttontable = self.button_table }
    end
    self.height = full_height
    if context then
        table.insert(self.frame[1], self.note_menu and 3 or 2, context)
        self.frame[1]:resetLayout()
    end
end

return {
    viewer = BookNoteViewer, show = showBookPassage, close = closeBookPassage,
    confirm = showNoteConfirmation, closeConfirmation = closeNoteConfirmation,
}
