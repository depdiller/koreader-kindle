local logger = require("logger")
logger.info("Applying highlight navigation patch")

local ReaderHighlight = require("apps/reader/modules/readerhighlight")
local TextViewer = require("ui/widget/textviewer")
local UIManager = require("ui/uimanager")
local Event = require("ui/event")
local BD = require("ui/bidi")
local T = require("ffi/util").template
local _ = require("gettext")

local orig_showChooseHighlightDialog = ReaderHighlight.showChooseHighlightDialog

function ReaderHighlight:showChooseHighlightDialog(highlights)
    local noted = {}
    for _, index in ipairs(highlights) do
        if self.ui.annotation.annotations[index].note then
            table.insert(noted, index)
        end
    end
    if #noted >= 2 then
        self:_showNavigableNote(noted, 1)
        return true
    end
    return orig_showChooseHighlightDialog(self, highlights)
end

function ReaderHighlight:_showNavigableNote(noted, nav_idx)
    local index = noted[nav_idx]
    local item = self.ui.annotation.annotations[index]
    local total = #noted

    local prev_text = "◁◁"
    local next_text = "▷▷"
    if BD.mirroredUILayout() then
        prev_text, next_text = next_text, prev_text
    end

    local textviewer
    textviewer = TextViewer:new{
        title = T(_("Note %1 / %2"), nav_idx, total),
        show_menu = false,
        text = item.note,
        width = math.floor(math.min(self.screen_w, self.screen_h) * 0.8),
        height = math.floor(math.max(self.screen_w, self.screen_h) * 0.4),
        anchor = function()
            return self:_getDialogAnchor(textviewer, index)
        end,
        buttons_table = {
            {
                {
                    text = _("Delete note"),
                    callback = function()
                        UIManager:close(textviewer)
                        local annotation = self.ui.annotation.annotations[index]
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
                    callback = function()
                        UIManager:close(textviewer)
                        self:editNote(index)
                    end,
                },
            },
            {
                {
                    text = _("Delete highlight"),
                    callback = function()
                        UIManager:close(textviewer)
                        self:deleteHighlight(index)
                    end,
                },
                {
                    text = _("Highlight menu"),
                    callback = function()
                        UIManager:close(textviewer)
                        self:showHighlightDialog(index)
                    end,
                },
            },
            {
                {
                    text = prev_text,
                    vsync = true,
                    callback = function()
                        UIManager:close(textviewer)
                        local new_idx = nav_idx > 1 and (nav_idx - 1) or total
                        self:_showNavigableNote(noted, new_idx)
                    end,
                },
                {
                    text = next_text,
                    vsync = true,
                    callback = function()
                        UIManager:close(textviewer)
                        local new_idx = nav_idx < total and (nav_idx + 1) or 1
                        self:_showNavigableNote(noted, new_idx)
                    end,
                },
            },
        },
    }
    UIManager:show(textviewer)
end

logger.info("Highlight navigation patch applied successfully")
