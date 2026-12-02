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
local util = require("util")
local _ = require("gettext")

local ICON_SIZE = Screen:scaleBySize(30)

local REMOVE_BUTTON_IDS = {
    highlight = true,
    wikipedia = true,
    search = true,
    close = true,
}

local SHORT_LABELS = {
    ["Dictionary AI"] = "Dict AI",
}

local function modifyDictButtons(buttons)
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

local orig_ButtonTable_init = ButtonTable.init
function ButtonTable:init()
    local owner = self.show_parent
    if self.zero_sep and getmetatable(owner) == DictQuickLookup and not owner.is_wiki
            and not owner.is_wiki_fullpage and Device:isTouchDevice() then
        modifyDictButtons(self.buttons)
    end
    return orig_ButtonTable_init(self)
end

local orig_init = DictQuickLookup.init
function DictQuickLookup:init()
    orig_init(self)

    local hold_release = self.ges_events and self.ges_events.HoldReleaseText
    if self.is_wiki or self.is_wiki_fullpage or not hold_release then return end

    local lookup_selection = hold_release.args
    local dict_self = self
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
        local line_h = text_w and text_w.line_height_px or Screen:scaleBySize(30)
        local zone_h = math.floor(line_h * 1.5)
        local zone_y = hold_pos.y - math.floor(zone_h / 2)

        local ui = dict_self.ui
        local book_highlight = dict_self.highlight
        if not ui or book_highlight ~= ui.highlight then book_highlight = nil end

        local popup
        popup = ButtonDialog:new{
            width_factor = 0.4,
            buttons = {
                {
                    {
                        icon = "hl.add-note",
                        icon_width = ICON_SIZE,
                        icon_height = ICON_SIZE,
                        enabled = book_highlight ~= nil and book_highlight.selected_text ~= nil,
                        callback = function()
                            UIManager:close(popup)
                            dict_self:clearDictionaryHighlight()
                            local index = book_highlight:saveHighlightFormatted(true, "none", nil)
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
                            local ok, err = pcall(function()
                                local source_word = dict_self.word or dict_self.lookupword
                                if not source_word or source_word == "" then
                                    source_word = text
                                end
                                if not source_word or source_word == "" then
                                    UIManager:show(Notification:new{ text = _("No word to add.") })
                                    return
                                end
                                local VocabNotes = package.loaded["vocab_notes"]
                                if not VocabNotes then
                                    UIManager:show(Notification:new{ text = _("Vocabulary notes not available.") })
                                    return
                                end
                                local selected = book_highlight and book_highlight.selected_text
                                local entry = {
                                    word = source_word,
                                    book_title = VocabNotes.getBookTitle(ui),
                                    note = text,
                                    time = os.time(),
                                }
                                if selected then
                                    local highlight = util.cleanupSelectedText(selected.text)
                                    if highlight ~= source_word then entry.highlight = highlight end
                                    entry.prev_context, entry.next_context = book_highlight:getSelectedWordContext(15)
                                end
                                local saved, save_error = VocabNotes.saveDefinition(entry)
                                if not saved then error(save_error or "could not save vocabulary definition", 0) end
                                if selected then
                                    local note_saved, note_error = pcall(function()
                                        local index = book_highlight:saveHighlightFormatted(true, "none", nil)
                                        local annotation = index and ui.annotation.annotations[index]
                                        if not annotation then error("could not save book note", 0) end
                                        annotation.note = text
                                        ui:handleEvent(Event:new("AnnotationsModified",
                                            { annotation, nb_highlights_added = -1, nb_notes_added = 1 }))
                                    end)
                                    if not note_saved then
                                        logger.warn("Dictionary vocabulary saved, book note failed:", note_error)
                                        UIManager:show(Notification:new{
                                            text = _("Saved to vocabulary builder, but the book note could not be saved."),
                                        })
                                        return
                                    end
                                end
                                UIManager:show(Notification:new{
                                    text = _("Saved to vocabulary builder."),
                                })
                            end)
                            dict_self:clearDictionaryHighlight()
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
