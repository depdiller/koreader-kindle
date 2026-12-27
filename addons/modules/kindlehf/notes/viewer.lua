local Device = require("device")
local Screen = Device.screen
local Size = require("ui/size")
local UIManager = require("ui/uimanager")
local BD = require("ui/bidi")
local T = require("ffi/util").template
local _ = require("gettext")

local ButtonDialog = require("ui/widget/buttondialog")
local Layout = require("kindle_action_layout")
local PagePreview = require("kindle_vocab_passage")
local Windows = require("kindle_dialog_ownership")
local BookNote = require("kindle_book_passage")

local function confirmRemoval(viewer, note, only_text)
    BookNote.confirm(viewer, {
        text = only_text and _("Remove the note text and keep the highlight?")
            or note.item.drawer == "none" and _("Remove this note?")
            or _("Remove this annotation and its note?"),
        ok_text = _("Remove"),
        ok_callback = function()
            return note.remove(only_text, function() viewer:onClose() end)
        end,
    })
end

local function showMore(viewer, note, button_height)
    if viewer._note_actions then return end
    local titlebar = viewer.titlebar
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
    local action = viewer._note_overflow
    if action then
        add(action.id, action.text, action.callback)
    end
    local function removeText() confirmRemoval(viewer, note, true) end
    local function removeAll() confirmRemoval(viewer, note, false) end
    if note.item.drawer ~= "none" then
        add("highlight_menu", _("Edit highlight…"), note.editHighlight)
        add("remove_note_text", _("Remove note text…"), removeText)
        add("remove_annotation", _("Remove annotation…"), removeAll)
    else
        add("remove_book_note", _("Remove note…"), removeAll)
    end
    local gap = Size.margin.default
    dialog = ButtonDialog:new{
        width = math.min(viewer.width - 2 * gap, Screen:scaleBySize(340)),
        shrink_unneeded_width = true,
        buttons = buttons,
    }
    Layout.attachTitleMenu(dialog, titlebar, viewer)
    Windows.show(viewer, dialog, "_note_actions")
end

local function navigation(note, button_height, currentViewer)
    if note.total <= 1 then return end
    local function go(step)
        local viewer = currentViewer()
        if not Windows.isActive(viewer) then return end
        viewer:onClose()
        note.go(step)
    end
    return {
        { icon = BD.mirroredUILayout() and "chevron.right" or "chevron.left", id = "previous_note",
            height = button_height, callback = function() go(-1) end },
        { icon = BD.mirroredUILayout() and "chevron.left" or "chevron.right", id = "next_note",
            height = button_height, callback = function() go(1) end },
    }
end

return function(reader, note, previewPosition, anchor)
    local button_height = Layout.buttonHeight()
    local viewer
    local function previewPage()
        return PagePreview.pageFor(reader.ui, previewPosition())
    end
    local function showPage()
        if viewer._book_passage or not note.currentIndex() then return end
        local page_number, page_count = previewPage()
        if page_number then PagePreview.show(viewer, reader.ui, page_number, page_count, note.isPresent) end
    end
    local width = math.floor(math.min(reader.screen_w, reader.screen_h) * 0.9)
    local actions = {
        { text = _("Edit note"), id = "edit_book_note", height = button_height, font_bold = true, callback = note.edit },
    }
    if previewPage() then
        actions[#actions + 1] = { text = _("View page"), id = "view_note_page", font_bold = false, callback = showPage }
    end
    local total, nav_idx, item = note.total, note.position, note.item
    viewer = BookNote.viewer:new{
        title = total == 1 and _("Book note") or T(_("Book note · %1 of %2"), nav_idx, total),
        text = item.note,
        book_title = (reader.ui.doc_props or {}).display_title,
        book_passage = item.text,
        annotation_item = item,
        annotation_index = note.currentIndex,
        alignment = "left",
        auto_para_direction = true,
        width = width,
        height = math.min(reader.screen_h - Size.padding.default * 2, button_height * 8 + Screen:scaleBySize(100)),
        anchor = function() return anchor(viewer, note.currentIndex()) end,
        buttons_table = { actions },
        note_navigation = navigation(note, button_height, function() return viewer end),
        note_menu = function() showMore(viewer, note, button_height) end,
    }
    Windows.show(reader.ui, viewer)
end
