local context = ...
local noop = context.noop
local ReaderHighlight = context.ReaderHighlight
local shown = context.shown
local UIManager = context.UIManager

-- A saved PDF highlight can start at half a pixel. Check the extra coverage
-- after layout, including the native feedback flush before the button callback.
function UIManager:getTopmostVisibleWidget() return next(shown) end
local refresh
function UIManager:setDirty(_, mode, box)
    refresh = type(mode) == "function" and mode or function() return mode, box end
end
local function rect(x, y, w, h)
    return { x = x, y = y, w = w, h = h, copy = function(self)
        return { x = self.x, y = self.y, w = self.w, h = self.h }
    end }
end
local function coverage(mode, box, y, height)
    local actual, region = assert(refresh)()
    assert(actual == mode and region ~= box and region.x == box.x and region.w == box.w)
    assert(region.y == y and region.h == height and box.y == y + 0.5 and box.h == height - 1)
    refresh = nil
end
local row = {text = "Overlapping note", {dimen = rect(25, 378.5, 532, 42)},
    _doFeedbackHighlight = function() return true end, _undoFeedbackHighlight = noop}
local chooser = {cropping_widget = {}, buttontable = {buttons_layout = {{row}}}}
local epub = setmetatable({chooser = chooser}, {__index = ReaderHighlight})
assert(epub:showChooseHighlightDialog({4}) == 4 and not next(shown))
assert(epub:showChooseHighlightDialog({4, 5}) == true and shown[chooser])
assert(row:_doFeedbackHighlight())
coverage("fast", row[1].dimen, 378, 43)
UIManager:close(chooser)
local failure = {}
local button = { text = "Style", { dimen = rect(124, 393.5, 87, 40) },
    _doFeedbackHighlight = function() return "pressed" end,
    _undoFeedbackHighlight = function(_, translucent) assert(translucent == false) end }
local editor = { name = "edit_highlight_dialog", buttontable = { buttons_layout = {{ button }} },
    getContentSize = function(self) return self.box end,
    onCloseWidget = function(self) if self.fail then error(failure) end end }
local pdf = setmetatable({ ui = { paging = true }, document = { is_pdf = true },
    selected_text = {}, editor = editor, show_error = failure }, { __index = ReaderHighlight })
pdf:init()
local ok, err = pcall(pdf.showHighlightDialog, pdf, 7)
assert(not ok and err == failure and not refresh and not next(shown))
pdf.show_error = nil
assert(pdf:showHighlightDialog(7) == editor)
editor.box = rect(30, 389.5, 540, 93)
coverage("ui", editor.box, 389, 94)
assert(button:_doFeedbackHighlight() == "pressed")
coverage("fast", button[1].dimen, 393, 41)
button:_undoFeedbackHighlight(false)
coverage("fast", button[1].dimen, 393, 41)
editor.fail = true
ok, err = pcall(UIManager.close, UIManager, editor)
assert(not ok and err == failure and shown[editor] and not refresh)
editor.fail = false
UIManager:close(editor)
coverage("ui", editor.box, 389, 94)
pdf:onShowHighlightMenu(7)
local more = pdf.highlight_dialog
more:onShow()
more.movable.dimen = rect(18, 389.5, 379, 135)
coverage("[ui]", more.movable.dimen, 389, 136)
UIManager:close(more)
coverage("ui", more.movable.dimen, 389, 136)
pdf.selected_text = {}
pdf:onShowHighlightMenu()
local reflow = pdf.highlight_dialog
reflow:onShow()
reflow.movable.dimen = rect(39, 725.5, 834, 132)
coverage("[ui]", reflow.movable.dimen, 725, 133)
reflow.movable.dimen = rect(18, 342, 441, 69)
UIManager:close(reflow)
local mode, box = refresh()
assert(mode == "ui" and box == reflow.movable.dimen, "An integer PDF anchor must keep its region")
print("Reading menu order, factory snapshots, failed close, retry, rotation and PDF refresh passed")
