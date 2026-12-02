local logger = require("logger")
logger.info("Applying edit-note margins patch")

local InputDialog = require("ui/widget/inputdialog")
local ReaderBookmark = require("apps/reader/modules/readerbookmark")
local Device = require("device")
local Screen = Device.screen

local orig_init = InputDialog.init
function InputDialog:init(reinit)
    local margin = self.screen_margin
    if margin then
        local real_getHeight = Screen.getHeight
        Screen.getHeight = function(s) return real_getHeight(s) - 2 * margin end
        local ok, err = pcall(orig_init, self, reinit)
        Screen.getHeight = real_getHeight
        if not ok then error(err) end
        local real_h = real_getHeight(Screen)
        self.screen_height = real_h
        local kb_h = self.keyboard_visible and self._input_widget:getKeyboardDimen().h or 0
        self[1].dimen.h = real_h - kb_h
        if self.ges_events and self.ges_events.Tap then
            self.ges_events.Tap[1].range.h = real_h
        end
    else
        orig_init(self, reinit)
    end
end

local orig_setBookmarkNote = ReaderBookmark.setBookmarkNote
function ReaderBookmark:setBookmarkNote(item_or_index, is_new_note, new_note, caller_callback)
    local orig_new = InputDialog.new
    InputDialog.new = function(cls, opts)
        InputDialog.new = orig_new
        opts.screen_margin = Screen:scaleBySize(15)
        opts.width = math.floor(Screen:getWidth() * 0.9)
        return orig_new(cls, opts)
    end
    local ok, err = pcall(orig_setBookmarkNote, self, item_or_index, is_new_note, new_note, caller_callback)
    InputDialog.new = orig_new
    if not ok then error(err) end
end

logger.info("Edit-note margins patch applied successfully")
