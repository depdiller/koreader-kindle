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

local orig_writePdfAnnotation = ReaderHighlight.writePdfAnnotation

function ReaderHighlight:writePdfAnnotation(action, item, content)
    -- Note-only items have no corresponding markup in the PDF.
    if item.drawer ~= "none" then
        if action == "content" and content == nil and self.document.is_pdf then
            -- MuPDF requires a C string when clearing the annotation contents.
            content = ""
        end
        return orig_writePdfAnnotation(self, action, item, content)
    end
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
    if item.note and item.drawer == "none" then
        self:_showNavigableNote({ index }, 1)
        return true
    end
    return orig_showHighlightNoteOrDialog(self, index)
end

function ReaderHighlight:_showNavigableNote(noted, nav_idx)
    local index = noted[nav_idx]
    local item = self.ui.annotation.annotations[index]
    local total = #noted
    local target = math.ceil(9.6 * (Device.display_dpi or Screen:getDPI()) / 25.4)
    local button_height = target - 2 * Size.padding.buttontable
    local rows = total > 1 and 3 or 2
    -- Reserve some reading space even when the navigation row is present.
    local min_height = (rows + 2) * target + Screen:scaleBySize(90)

    local prev_text = "◁◁"
    local next_text = "▷▷"
    if BD.mirroredUILayout() then
        prev_text, next_text = next_text, prev_text
    end

    local textviewer
    textviewer = TextViewer:new{
        title = total == 1 and _("Note") or T(_("Note %1 / %2"), nav_idx, total),
        show_menu = false,
        text = item.note,
        width = math.floor(math.min(self.screen_w, self.screen_h) * 0.9),
        height = math.min(self.screen_h - Size.padding.default * 2,
            math.max(min_height, math.floor(math.max(self.screen_w, self.screen_h) * 0.4))),
        anchor = function()
            return self:_getDialogAnchor(textviewer, index)
        end,
        buttons_table = {
            {
                {
                    text = _("Delete note"),
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        local annotation = self.ui.annotation.annotations[index]
                        if annotation.drawer == "none" then
                            self:deleteHighlight(index)
                            return
                        end
                        annotation.note = nil
                        self.ui:handleEvent(Event:new("AnnotationsModified",
                                { annotation, nb_highlights_added = 1, nb_notes_added = -1 }))
                        self:writePdfAnnotation("content", annotation, nil)
                        if self.view.highlight.note_mark then
                            UIManager:setDirty(self.dialog, "ui")
                        end
                    end,
                },
                {
                    text = _("Edit note"),
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        if item.drawer == "none" then
                            self.ui.bookmark:setBookmarkNote(index, nil, nil, function()
                                if not item.note then
                                    self:deleteHighlight(index)
                                elseif self.view.highlight.note_mark then
                                    UIManager:setDirty(self.dialog, "ui")
                                end
                            end)
                        else
                            self:editNote(index)
                        end
                    end,
                },
            },
            {
                {
                    text = _("Delete highlight"),
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        self:deleteHighlight(index)
                    end,
                },
                {
                    text = _("Highlight menu"),
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        self:showHighlightDialog(index)
                    end,
                },
            },
            total > 1 and {
                {
                    text = prev_text,
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        local new_idx = nav_idx > 1 and (nav_idx - 1) or total
                        self:_showNavigableNote(noted, new_idx)
                    end,
                },
                {
                    text = next_text,
                    height = button_height,
                    font_bold = false,
                    callback = function()
                        UIManager:close(textviewer)
                        local new_idx = nav_idx < total and (nav_idx + 1) or 1
                        self:_showNavigableNote(noted, new_idx)
                    end,
                },
            } or nil,
        },
    }
    UIManager:show(textviewer)
end

logger.info("Highlight navigation patch applied successfully")
