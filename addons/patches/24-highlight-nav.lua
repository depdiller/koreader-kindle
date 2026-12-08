local logger = require("logger")
logger.info("Applying highlight navigation patch")

local ReaderUI = require("apps/reader/readerui")
local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local BD = require("ui/bidi")
local T = require("ffi/util").template
local _ = require("gettext")

local ButtonDialog = require("ui/widget/buttondialog")
local ButtonTable = require("ui/widget/buttontable")
local ConfirmBox = require("ui/widget/confirmbox")
local InfoMessage = require("ui/widget/infomessage")
local Layout = require("kindle_action_layout")
local PagePreview = require("kindle_vocab_passage")
local Quote = require("kindle_quote_style")
local Windows = require("kindle_dialog_ownership")
local FrameContainer = require("ui/widget/container/framecontainer")
local VerticalGroup = require("ui/widget/verticalgroup")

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
    Windows.show(owner, ConfirmBox:new(opts), "_note_confirmation")
end

local function noteButtonHeight()
    return Layout.buttonHeight()
end

local original_closeReader = ReaderUI.onClose
function ReaderUI:onClose(full_refresh)
    -- Cancel document-owned dialogs while the document and its annotations are still available.
    Windows.closeChildren(self)
    return original_closeReader(self, full_refresh)
end

local BookNoteViewer = TextViewer:extend{}

local function centerNoteActions(left, right, width)
    local available = width - Size.line.medium
    local left_width = math.floor(available / 2)
    local right_width = available - left_width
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
    local rows = self._note_buttons or self.buttons_table
    self._note_buttons = rows
    self.buttons_table = rows
    local source
    if preview and preview.line_with_ellipsis then
        source = {
            text = _("Read full passage…"),
            id = "full_book_passage",
            height = noteButtonHeight(),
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

package.loaded.kindle_book_passage = {
    viewer = BookNoteViewer, show = showBookPassage, close = closeBookPassage,
    confirm = showNoteConfirmation, closeConfirmation = closeNoteConfirmation,
}

function ReaderHighlight:getExtendedHighlightPage(pos0, pos1, page)
    if page < pos0.page or page > pos1.page then return {} end

    local boxes = self.document:getTextBoxes(page)
    local first_line = boxes and boxes[1]
    local last_line = boxes and boxes[#boxes]
    local first_word = first_line and first_line[1]
    local last_word = last_line and last_line[#last_line]
    if not first_word or not last_word then
        -- The native range keeps a slot for each page, including pages without text.
        return {
            text = "",
            pboxes = {},
            pos0 = { page = page, x = 0, y = 0 },
            pos1 = { page = page, x = 0, y = 0 },
        }
    end

    local start = page == pos0.page and { page = page, x = pos0.x, y = pos0.y }
        or { page = page, x = first_word.x0, y = first_word.y0 }
    local ends_at_page_bottom = page == pos0.page or page < pos1.page
    local finish = ends_at_page_bottom and { page = page, x = last_word.x1, y = last_word.y1 }
        or { page = page, x = pos1.x, y = pos1.y }
    local selected = self.document:getTextFromPositions(start, finish)
    local text = selected.text
    if page < pos1.page and text ~= "" then text = text .. " " end
    return { text = text, pboxes = selected.pboxes, pos0 = start, pos1 = finish }
end

local orig_writePdfAnnotation = ReaderHighlight.writePdfAnnotation

function ReaderHighlight:writePdfAnnotation(action, item, content)
    if item.drawer == "none" then return end -- Note-only items have no markup in the PDF.
    if action == "content" and self.document.is_pdf and self.highlight_write_into_pdf and not self.ui.rolling then
        local placements = {}
        local first_page, last_page = item.pos0.page, item.pos1.page
        for page = first_page, last_page do
            local part = first_page == last_page and item or item.ext and item.ext[page]
            if not part or type(part.pboxes) ~= "table" then
                error("Missing saved PDF note placement geometry on page " .. page, 0)
            end
            if #part.pboxes > 0 then
                placements[#placements + 1] = { page = page, pboxes = part.pboxes }
            end
        end
        if #placements > 0 then
            -- MuPDF requires a C string when clearing the annotation contents.
            return self.document:updateHighlightContentsBatch(placements, item.drawer, content or "")
        end
        return
    end
    if item.ext and self.highlight_write_into_pdf then
        for _, part in pairs(item.ext) do
            if part.pboxes and #part.pboxes == 0 then
                -- Write only visible markup. MuPDF needs at least one quad per annotation.
                for page = item.pos0.page, item.pos1.page do
                    local page_part = item.ext[page]
                    if page_part and page_part.pboxes and #page_part.pboxes > 0 then
                        local markup = self:getSavedExtendedHighlightPage(item, page)
                        orig_writePdfAnnotation(self, action, markup, content)
                        if action == "save" then page_part.pboxes = markup.pboxes end
                    end
                end
                return
            end
        end
    end
    return orig_writePdfAnnotation(self, action, item, content)
end

function ReaderHighlight:removeBookNoteText(item)
    local ok, problem = pcall(self.writePdfAnnotation, self, "content", item, nil)
    if not ok then
        logger.warn("Unable to remove book note text", problem)
        local message = self.document._kindlehf_pdf_write_blocked
            and _("PDF changes could not be restored. Reopen this book to edit its notes.")
            or _("Could not remove the note text.")
        UIManager:show(InfoMessage:new{ text = message })
        return false
    end
    item.note = nil
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, nb_notes_added = -1 }))
    if self.view.highlight.note_mark then UIManager:setDirty(self.dialog, "ui") end
    return true
end

local orig_showChooseHighlightDialog = ReaderHighlight.showChooseHighlightDialog

function ReaderHighlight:showChooseHighlightDialog(highlights)
    if #highlights < 2 then
        return orig_showChooseHighlightDialog(self, highlights)
    end
    for _, index in ipairs(highlights) do
        if not self.ui.annotation.annotations[index].note then
            return orig_showChooseHighlightDialog(self, highlights)
        end
    end
    self:_showNavigableNote(highlights, 1)
    return true
end

local orig_showHighlightNoteOrDialog = ReaderHighlight.showHighlightNoteOrDialog

function ReaderHighlight:showHighlightNoteOrDialog(index)
    local item = self.ui.annotation.annotations[index]
    if item.note then
        self:_showNavigableNote({ index }, 1)
        return true
    end
    return orig_showHighlightNoteOrDialog(self, index)
end

local original_showHighlightDialog = ReaderHighlight.showHighlightDialog
function ReaderHighlight:showHighlightDialog(index)
    local previous = UIManager:getTopmostVisibleWidget()
    original_showHighlightDialog(self, index)
    local menu = UIManager:getTopmostVisibleWidget()
    if not menu or menu == previous or menu.name ~= "edit_highlight_dialog" then return end
    local item = self.ui.annotation.annotations[index]
    for window in UIManager:topdown_widgets_iter() do
        if window.note_menu and window.annotation_item == item then
            -- Style → Highlight menu can reopen the same toolbar from the native flow.
            Windows.track(window, menu, "_highlight_menu")
            local close = menu.onCloseWidget
            function menu:onCloseWidget()
                close(self)
                if not Windows.isClosing(window) then window:onShow() end
            end
            UIManager:setDirty(self.dialog, "partial", window.frame.dimen)
            break
        end
    end
end

local function trackHighlightChild(open)
    return function(self, ...)
        local toolbar = UIManager:getTopmostVisibleWidget()
        local owner = toolbar and toolbar.name == "edit_highlight_dialog" and toolbar._kindle_dialog_owner
        open(self, ...)
        if not owner then return end
        local child = UIManager:getTopmostVisibleWidget()
        if child and child ~= toolbar then Windows.track(owner, child) end
    end
end

-- The native toolbar closes after each of these calls. Its replacements belong to Book note.
ReaderHighlight.showHighlightStyleDialog = trackHighlightChild(ReaderHighlight.showHighlightStyleDialog)
ReaderHighlight.showHighlightColorDialog = trackHighlightChild(ReaderHighlight.showHighlightColorDialog)
ReaderHighlight.onShowHighlightMenu = trackHighlightChild(ReaderHighlight.onShowHighlightMenu)

function ReaderHighlight:_showNavigableNote(noted, nav_idx)
    local index = noted[nav_idx]
    local annotations = self.ui.annotation.annotations
    local item = annotations[index]
    local total = #noted
    local button_height = noteButtonHeight()
    local textviewer
    local function currentIndex()
        if annotations[index] == item then return index end
        for i, current in ipairs(annotations) do
            if current == item then return i end
        end
    end
    local function remove(only_text)
        showNoteConfirmation(textviewer, {
            text = only_text and _("Remove the note text and keep the highlight?")
                or item.drawer == "none" and _("Remove this note?")
                or _("Remove this annotation and its note?"),
            ok_text = _("Remove"),
            ok_callback = function()
                local current = currentIndex()
                if not current then return end
                if only_text then
                    if self:removeBookNoteText(item) then textviewer:onClose() end
                else
                    textviewer:onClose()
                    return self:deleteHighlight(current)
                end
            end,
        })
    end
    local function showMore()
        if textviewer._note_actions then return end
        local titlebar = textviewer.titlebar
        local dialog
        local buttons = {}
        local function add(id, text, callback)
            buttons[#buttons + 1] = { {
                id = id,
                text = text,
                height = button_height,
                font_bold = false,
                align = "left",
                callback = function()
                    UIManager:close(dialog)
                    callback()
                end,
            } }
        end
        local action = textviewer._note_overflow
        if action then
            add(action.id, action.text, action.callback)
        end
        if item.drawer ~= "none" then
            add("highlight_menu", _("Edit highlight…"), function()
                local current = currentIndex()
                if not current then return end
                self:showHighlightDialog(current)
            end)
            add("remove_note_text", _("Remove note text…"), function() remove(true) end)
            add("remove_annotation", _("Remove annotation…"), function() remove(false) end)
        else
            add("remove_book_note", _("Remove note…"), function() remove(false) end)
        end
        local gap = Size.margin.default
        dialog = ButtonDialog:new{
            width = math.min(textviewer.width - 2 * gap, Screen:scaleBySize(340)),
            shrink_unneeded_width = true,
            buttons = buttons,
        }
        Layout.attachTitleMenu(dialog, titlebar, textviewer)
        Windows.show(textviewer, dialog, "_note_actions")
    end
    local function edit()
        local current = currentIndex()
        if not current then return end
        if item.drawer == "none" then
            self.ui.bookmark:setBookmarkNote(current, nil, nil, function()
                if not item.note then
                    self:deleteHighlight(current)
                elseif self.view.highlight.note_mark then
                    UIManager:setDirty(self.dialog, "ui")
                end
            end)
        else
            self:editNote(current)
        end
    end
    local function previewPage()
        local position = item.page
        if self.ui.paging and type(item.pos0) == "table" then
            position = item.pos0.page or position
        elseif self.ui.rolling and type(position) ~= "string" then
            position = item.pos0
        end
        return PagePreview.pageFor(self.ui, position)
    end
    local function showPage()
        if textviewer._book_passage or not currentIndex() then return end
        local page_number, page_count = previewPage()
        if page_number then
            PagePreview.show(textviewer, self.ui, page_number, page_count,
                function() return currentIndex() ~= nil and item.note ~= nil end)
        end
    end
    local width = math.floor(math.min(self.screen_w, self.screen_h) * 0.9)
    local actions = {
        { text = _("Edit note"), id = "edit_book_note", height = button_height, font_bold = true, callback = edit },
    }
    if previewPage() then
        actions[#actions + 1] = { text = _("View page"), id = "view_note_page", font_bold = false, callback = showPage }
    end
    local navigation
    if total > 1 then
        local function go(step)
            textviewer:onClose()
            self:_showNavigableNote(noted, (nav_idx - 1 + step) % total + 1)
        end
        navigation = {
            { icon = BD.mirroredUILayout() and "chevron.right" or "chevron.left", id = "previous_note",
                height = button_height, callback = function() go(-1) end },
            { icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right", id = "next_note",
                height = button_height, callback = function() go(1) end },
        }
    end
    textviewer = BookNoteViewer:new{
        title = total == 1 and _("Book note") or T(_("Book note · %1 of %2"), nav_idx, total),
        text = item.note,
        book_title = (self.ui.doc_props or {}).display_title,
        book_passage = item.text,
        annotation_item = item,
        annotation_index = currentIndex,
        alignment = "left",
        auto_para_direction = true,
        width = width,
        height = math.min(self.screen_h - Size.padding.default * 2, button_height * 8 + Screen:scaleBySize(100)),
        anchor = function()
            local current = currentIndex()
            if not current then return end
            if G_reader_settings:readSetting("highlight_dialog_position") == "gesture" then
                local boxes = self:getHighlightVisibleBoxes(current)
                if not boxes or #boxes == 0 then return end
            end
            return self:_getDialogAnchor(textviewer, current)
        end,
        buttons_table = { actions },
        note_navigation = navigation,
        note_menu = showMore,
    }
    Windows.show(self.ui, textviewer)
end

logger.info("Highlight navigation patch applied successfully")
