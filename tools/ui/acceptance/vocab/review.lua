local Geom = require("ui/geometry")
local BD = require("ui/bidi")

local controls, layout, ratings = ...
local center = controls.center
local exec = controls.exec
local gesture = controls.gesture
local identical = controls.identical
local notice = controls.notice
local openWords = controls.openWords
local override = controls.override
local reject = controls.reject
local reviewAction = controls.reviewAction
local state = controls.state
local tap = controls.tap
local buttons = layout.buttons
local strip = layout.strip

local function startReview(reader)
    exec("UPDATE vocabulary SET due_time=0, review_count=0, streak_count=0, review_time=NULL")
    local words = openWords(reader)
    local start = strip(words, "bottom", {{"Start review", true, "1 card due"}})[1].dimen
    gesture("tap", Geom:new{x = start.x + start.w - 1, y = center(start).y})
    assert(words._view_mode == "card" and state(words).word == "Reader")
    return words
end

local function grade(reader, probe, label, size)
    local words = startReview(reader)
    local prompt = {{"Show answer", true}}
    local grades = {{"Again", true, "5m"}, {"Remembered", true, "30m"}}
    assert(not state(words).revealed and not reviewAction(words, "Again"))
    strip(words, "bottom", prompt, true)
    local Scroll = require("ui/widget/scrolltextwidget")
    local create = Scroll.new
    local face = require("ui/font"):getFace("cfont", size)
    override(Scroll, "new", function(self, spec)
        if spec.dialog == words and spec.text:find("Original definition", 1, true) then spec.face = face end
        return create(self, spec)
    end, function()
        local Button = require("ui/widget/button")
        local init = Button.init
        override(Button, "init", function(button)
            if button.text == "Again" or button.text == "Remembered" then
                button.text_font_size = size == 16 and 16 or 20
            end
            return init(button)
        end, function() tap(reviewAction(words, "Show answer")) end)
    end)
    local original = state(words)
    assert(original.revealed and words.review_answer_widget.face == face)
    assert(not reviewAction(words, "Show answer"))
    local again, remembered = unpack(strip(words, "bottom", grades, true))
    local a, b = again.dimen, remembered.dimen
    for _, button in ipairs({again, remembered}) do
        assert(button.text_font_size == (size == 16 and 16 or 20))
    end
    probe(ratings, label .. "-ratings", buttons(again, remembered) .. "/" .. face.size .. "/" .. again.text_font_size)
    assert(identical(original, state(words)))
    reject("BEFORE UPDATE OF review_count ON vocabulary")
    gesture("tap", Geom:new{x = b.x + (a.x < b.x and 0 or b.w - 1), y = b.y + math.floor(b.h / 2)})
    exec("DROP TRIGGER reject")
    assert(identical(original, state(words)))
    notice(probe, ratings, label .. "-failure", "Unable to save review progress.")
    strip(words, "bottom", grades)
    exec("UPDATE vocabulary SET note='Revised answer'")
    tap(remembered)
    local stale = state(words)
    assert(not stale.revealed and stale.total == 0 and stale.note == "Revised answer")
    notice(probe, ratings, label .. "-changed", "This card changed. Show the answer again.")
    assert(not reviewAction(words, "Again") and not reviewAction(words, "Remembered"))
    tap(strip(words, "bottom", prompt)[1])
    tap(strip(words, "bottom", grades)[2])
    local done = state(words)
    assert(done.total == 1 and done.correct == 1 and #words.layout == 1)
    strip(words, "bottom", {{"Back to Words", true}})
    probe(ratings, label .. "-remembered", tostring(done.correct))
    words:onClose()
    exec("UPDATE vocabulary SET note='Original definition'")
    words = startReview(reader)
    tap(reviewAction(words, "Show answer"))
    local edge = reviewAction(words, "Again").dimen
    gesture("tap", Geom:new{x = edge.x + (BD.mirroredUILayout() and 0 or edge.w - 1),
        y = edge.y + math.floor(edge.h / 2)})
    done = state(words)
    assert(done.total == 1 and done.correct == 0)
    probe(ratings, label .. "-again", tostring(done.correct))
    words:onClose()
end

return {
    startReview = startReview,
    grade = grade,
}
