local logger = require("logger")
logger.info("Applying tidy dictionary patch")

local DictQuickLookup = require("ui/widget/dictquicklookup")
local ButtonTable = require("ui/widget/buttontable")
local UIManager = require("ui/uimanager")
local Device = require("device")
local Screen = Device.screen
local ButtonDialog = require("ui/widget/buttondialog")
local Notification = require("ui/widget/notification")
local Event = require("ui/event")
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

local REMOVE_BUTTON_IDS = {
    highlight = true,
    wikipedia = true,
    search = true,
    close = true,
    vocabulary = true,
}

local SHORT_LABELS = {
    ["Dictionary AI"] = "Dict AI",
}

local function modifyDictButtons(buttons, dict_popup)
    local koa_buttons = {}

    for i = #buttons, 1, -1 do
        local row = buttons[i]
        for j = #row, 1, -1 do
            local btn = row[j]
            if REMOVE_BUTTON_IDS[btn.id] then
                table.remove(row, j)
            elseif btn.text and btn.text:find("%(KOA%)") then
                btn.text = btn.text:gsub(" %(KOA%)$", " AI")
                btn.text = SHORT_LABELS[btn.text] or btn.text
                btn.font_size = 18
                btn.font_bold = false
                table.insert(koa_buttons, btn)
                table.remove(row, j)
            end
        end
        if #row == 0 then
            table.remove(buttons, i)
        end
    end

    local combined_row = {}
    for _, btn in ipairs(koa_buttons) do
        table.insert(combined_row, btn)
    end
    if #combined_row > 0 then
        table.insert(buttons, combined_row)
    end
end

local _modify_next_bt = nil
local orig_ButtonTable_init = ButtonTable.init
ButtonTable.init = function(bt_self)
    if _modify_next_bt then
        local dict_popup = _modify_next_bt
        _modify_next_bt = nil
        modifyDictButtons(bt_self.buttons, dict_popup)
    end
    orig_ButtonTable_init(bt_self)
end

local orig_init = DictQuickLookup.init
function DictQuickLookup:init()
    if not self.is_wiki_fullpage then
        _modify_next_bt = self
    end

    orig_init(self)

    if self.is_wiki_fullpage then return end

    local dict_self = self
    local orig_onGesture = self.onGesture
    self.onGesture = function(inst, ev)
        if ev.ges == "hold_release" and ev.pos then
            inst._last_hold_pos = { x = ev.pos.x, y = ev.pos.y }
        end
        return orig_onGesture(inst, ev)
    end

    self.ges_events.HoldReleaseText.args = function(text, hold_duration)
        local hold_pos = dict_self._last_hold_pos
        if not hold_pos then return end

        local text_w = dict_self.stw_widget and dict_self.stw_widget.text_widget
                    or dict_self.shw_widget and dict_self.shw_widget.htmlbox_widget
        local line_h = text_w and text_w.line_height_px or Screen:scaleBySize(30)
        local zone_h = math.floor(line_h * 1.5)
        local zone_y = hold_pos.y - math.floor(zone_h / 2)

        local popup
        popup = ButtonDialog:new{
            width_factor = 0.4,
            buttons = {
                {
                    {
                        icon = "hl.add-note",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            UIManager:close(popup)
                            dict_self:clearDictionaryHighlight()
                            local highlight = dict_self.ui and dict_self.ui.highlight
                            if highlight then
                                local index = highlight:saveHighlightFormatted(true, "none", nil)
                                if index then
                                    highlight:editNote(index, true, text)
                                end
                            end
                        end,
                    },
                    {
                        icon = "hl.copy",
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
                            dict_self.ui:handleEvent(Event:new("LookupWord", text))
                        end,
                    },
                    {
                        icon = "hl.vocab",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        callback = function()
                            UIManager:close(popup)
                            local ok, err = pcall(function()
                                local source_word = dict_self.word or dict_self.lookupword
                                if not source_word or source_word == "" then
                                    source_word = text
                                end
                                if not source_word or source_word == "" then
                                    UIManager:show(Notification:new{ text = _("No word to add.") })
                                    return
                                end
                                local ui = dict_self.ui
                                local prev_context, next_context, highlight
                                if ui and ui.highlight then
                                    if ui.highlight.selected_text then
                                        local sel = ui.highlight.selected_text
                                        if sel.text then
                                            local util = require("util")
                                            highlight = util.cleanupSelectedText(sel.text)
                                            if highlight == source_word then highlight = nil end
                                        end
                                        pcall(function()
                                            prev_context, next_context = ui.highlight:getSelectedWordContext(15)
                                        end)
                                        pcall(function()
                                            local index = ui.highlight:saveHighlightFormatted(true, "none", nil)
                                            if index then
                                                local annotation = ui.annotation.annotations[index]
                                                if annotation then
                                                    annotation.note = text
                                                    ui:handleEvent(Event:new("AnnotationsModified",
                                                        { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
                                                end
                                            end
                                        end)
                                    end
                                end
                                dict_self:clearDictionaryHighlight()
                                local VocabNotes = package.loaded["vocab_notes"]
                                if not VocabNotes then
                                    UIManager:show(Notification:new{ text = _("Vocabulary notes not available.") })
                                    return
                                end
                                local book_title = ui and ui.document and ui.document.file
                                    and ui.document.file:match("([^/]+)%.[^.]+$") or ""
                                local existing = VocabNotes.hasWord(source_word)
                                if existing then
                                    VocabNotes.updateNote(source_word, text)
                                else
                                    VocabNotes.insertOrUpdate({
                                        word = source_word,
                                        book_title = book_title,
                                        time = os.time(),
                                        note = text,
                                        prev_context = prev_context,
                                        next_context = next_context,
                                        highlight = highlight,
                                    })
                                end
                                UIManager:show(Notification:new{
                                    text = _("Saved to vocabulary builder."),
                                })
                            end)
                            if not ok then
                                logger.warn("Vocab add error:", err)
                                UIManager:show(Notification:new{
                                    text = _("Error adding to vocabulary."),
                                })
                            end
                        end,
                    },
                },
            },
            anchor = function()
                local content = popup:getContentSize()
                if not content then return { x = hold_pos.x, y = zone_y, h = zone_h, w = 0 } end
                local anchor_x = hold_pos.x - math.floor(content.w / 2)
                anchor_x = math.max(0, math.min(anchor_x, Screen:getWidth() - content.w))
                return { x = anchor_x, y = zone_y, h = zone_h, w = 0 }
            end,
            tap_close_callback = function()
                dict_self:clearDictionaryHighlight()
            end,
        }
        UIManager:show(popup)
    end
end

logger.info("Tidy dictionary patch applied successfully")
