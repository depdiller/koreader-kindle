local logger = require("logger")
logger.info("Applying highlight navigation patch")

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

local Button = require("ui/widget/button")
local ButtonDialog = require("ui/widget/buttondialog")
local ConfirmBox = require("ui/widget/confirmbox")
local Blitbuffer = require("ffi/blitbuffer")
local Font = require("ui/font")
local Layout = require("kindle_action_layout")
local Windows = require("kindle_dialog_ownership")
local FrameContainer = require("ui/widget/container/framecontainer")
local HorizontalGroup = require("ui/widget/horizontalgroup")
local HorizontalSpan = require("ui/widget/horizontalspan")
local TextBoxWidget = require("ui/widget/textboxwidget")
local TextWidget = require("ui/widget/textwidget")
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
    local viewer = TextViewer:new{
        title = _("Book passage"),
        text = passage,
        alignment = "left",
        auto_para_direction = true,
    }
    function viewer:onCloseWidget()
        if keyboard and not self.keep_keyboard_hidden and not Windows.isClosing(owner)
                and UIManager:isWidgetShown(owner) then
            owner:onShowKeyboard()
        end
        return TextViewer.onCloseWidget(self)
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

local BookNoteViewer = TextViewer:extend{}

function BookNoteViewer:init(reinit)
    local vertical = VerticalGroup:new{ align = "left" }
    local padding = Size.padding.large
    self.width = self.width or Screen:getWidth() - Screen:scaleBySize(30)
    local width = self.width - 2 * padding
    local face = Font:getFace("x_smallinfofont", 17)
    local secondary = Blitbuffer.COLOR_GRAY_3
    local page = TextWidget:new{ text = self.page_label, face = face, max_width = math.floor(width / 3) }
    local gap = Size.padding.large
    local book = TextWidget:new{
        text = self.book_title,
        face = face,
        max_width = width - page:getWidth() - gap,
    }
    vertical[1] = HorizontalGroup:new{ book, HorizontalSpan:new{ width = gap }, page }
    local passage = self.book_passage
    local needs_full_passage
    if passage and passage ~= "" then
        local preview = TextBoxWidget:new{
            text = passage,
            width = width,
            height = 2 * math.floor(1.3 * face.size + 0.5),
            height_adjust = true,
            height_overflow_show_ellipsis = true,
            fgcolor = secondary,
            line_height = 0.3,
            face = face,
            auto_para_direction = true,
        }
        local lines = preview:getAllLineCount()
        needs_full_passage = lines > 2
        vertical[2] = TextWidget:new{ text = _("Book passage"), face = face, fgcolor = secondary }
        vertical[3] = preview
    end
    local header = FrameContainer:new{ bordersize = 0, padding = padding, vertical }
    local full_height = self.height or Screen:getHeight() - Screen:scaleBySize(30)
    local rows = self._note_buttons or self.buttons_table
    self._note_buttons = rows
    self.buttons_table = rows
    if needs_full_passage then
        self.buttons_table = {}
        for i, row in ipairs(rows) do self.buttons_table[i] = row end
        local source = {
            text = _("Read full passage…"),
            id = "full_book_passage",
            height = noteButtonHeight(),
            font_bold = false,
            callback = function() showBookPassage(passage, self) end,
        }
        if self.passage_replaces_close then
            -- Bookmark Details already has a Close button in the title bar.
            local actions = { rows[#rows][1], source }
            Layout.fit(actions, self.width - 2 * self.button_padding)
            self.buttons_table[#rows] = actions
        else
            self.buttons_table[#rows + 1] = { source }
        end
    end
    self.height = full_height - header:getSize().h
    TextViewer.init(self, reinit)
    self.height = full_height
    table.insert(self.frame[1], 2, header)
    self.frame[1]:resetLayout()
end

local function noteMetadata(reader, item)
    local book = (reader.doc_props or {}).display_title or ""
    local page = item.mandatory or reader.bookmark:getBookmarkPageString(item.page)
    return book, T(_("Page %1"), page)
end

package.loaded.kindle_book_passage = {
    viewer = BookNoteViewer, show = showBookPassage, close = closeBookPassage, metadata = noteMetadata,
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
    if action == "content" and content == nil and self.document.is_pdf then
        -- MuPDF requires a C string when clearing the annotation contents.
        content = ""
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
    self:writePdfAnnotation("content", item, nil)
    item.note = nil
    self.ui:handleEvent(Event:new("AnnotationsModified",
        { item, nb_highlights_added = 1, nb_notes_added = -1 }))
    if self.view.highlight.note_mark then UIManager:setDirty(self.dialog, "ui") end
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

function ReaderHighlight:_showNavigableNote(noted, nav_idx)
    local index = noted[nav_idx]
    local annotations = self.ui.annotation.annotations
    local item = annotations[index]
    local total = #noted
    local button_height = noteButtonHeight()
    local book, page = noteMetadata(self.ui, item)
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
                UIManager:close(textviewer)
                if not only_text then return self:deleteHighlight(current) end
                self:removeBookNoteText(item)
            end,
        })
    end
    local function showMore()
        if textviewer._note_actions then return end
        local trigger = textviewer.button_table:getButtonById("book_note_actions")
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
        add("highlight_menu", _("Highlight menu…"), function()
            local current = currentIndex()
            if not current then return end
            UIManager:close(textviewer)
            self:showHighlightDialog(current)
        end)
        add("remove_note_text", _("Remove note text…"), function() remove(true) end)
        add("remove_annotation", _("Remove annotation…"), function() remove(false) end)
        local gap = Size.margin.default
        dialog = ButtonDialog:new{
            width = math.min(textviewer.width - 2 * gap, Screen:scaleBySize(340)),
            shrink_unneeded_width = true,
            buttons = buttons,
        }
        local frame = textviewer.frame.dimen
        Layout.attach(dialog, trigger.dimen, {
            parents = { textviewer.button_table.dimen },
            viewport = { x = frame.x, y = 0, w = frame.w, h = Screen:getHeight() },
        }, textviewer)
        Windows.show(textviewer, dialog, "_note_actions")
    end
    local function edit()
        local current = currentIndex()
        if not current then return end
        UIManager:close(textviewer)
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
    local width = math.floor(math.min(self.screen_w, self.screen_h) * 0.9)
    local dock_width = width - 2 * TextViewer.button_padding
    local secondary = item.drawer == "none"
        and { text = _("Remove note…"), id = "remove_book_note", callback = function() remove(false) end }
        or Layout.compactTrigger{
            text = _("More…"), id = "book_note_actions", font_size = Button.text_font_size, callback = showMore,
        }
    secondary.height = button_height
    secondary.font_bold = false
    local actions = {
        { text = _("Edit note"), id = "edit_book_note", height = button_height, font_bold = true, callback = edit },
        secondary,
    }
    local rows = { actions }
    if total > 1 then
        local function go(step)
            UIManager:close(textviewer)
            self:_showNavigableNote(noted, (nav_idx - 1 + step) % total + 1)
        end
        local arrow_width = Layout.target()
        local previous = { icon = BD.mirroredUILayout() and "chevron.right" or "chevron.left", id = "previous_note",
            height = button_height, callback = function() go(-1) end }
        local next_note = { icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right", id = "next_note",
            height = button_height, callback = function() go(1) end }
        if Layout.fit(actions, dock_width - 2 * (arrow_width + Size.line.medium)) then
            previous.width, next_note.width = arrow_width, arrow_width
            table.insert(actions, 1, previous)
            actions[#actions + 1] = next_note
        else
            Layout.fit(actions, dock_width)
            table.insert(rows, 1, { previous, next_note })
        end
    else
        Layout.fit(actions, dock_width)
    end
    for _, row in ipairs(rows) do Layout.styleToolbar(row) end
    textviewer = BookNoteViewer:new{
        title = total == 1 and _("Book note") or T(_("Book note · %1 of %2"), nav_idx, total),
        show_menu = false,
        text = item.note,
        book_title = book,
        page_label = page,
        book_passage = item.text,
        alignment = "left",
        auto_para_direction = true,
        width = width,
        height = math.min(self.screen_h - Size.padding.default * 2, button_height * 8 + Screen:scaleBySize(100)),
        anchor = function() return self:_getDialogAnchor(textviewer, currentIndex()) end,
        buttons_table = rows,
    }
    UIManager:show(textviewer)
end

logger.info("Highlight navigation patch applied successfully")
