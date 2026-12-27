local Geom = require("ui/geometry")
local UIManager = require("ui/uimanager")

local session = ...
local gesture = session.gestures.gesture
local shot = session.gestures.shot
local tap = session.gestures.tap
local top = session.gestures.top
local assertVerticallyCentered = session.header.assertVerticallyCentered
local registerCard = session.header.registerCard
local notes = session.notes
local output = session.output
local reader = session.reader

local function openCard(popup, file)
    session.stage = file
    UIManager:forceRePaint()
    local hit = assert(popup._vocabulary_status_hit)
    local chevron = popup._vocabulary_chevron.dimen
    assert(chevron.x >= hit.x and chevron.x + chevron.w <= hit.x + hit.w
        and chevron.y >= hit.y and chevron.y + chevron.h <= hit.y + hit.h,
        "The entire chevron should be inside the Vocabulary link")
    tap(chevron)
    local card = top()
    assert(card ~= popup and card.scroll_text_w)
    shot(output, file)
    registerCard(card, file)
    assertVerticallyCentered(card)
    session.stage = nil
    return card
end

local function openSaved(word, parent)
    assert(notes.openCard(word, reader, parent))
    return top()
end

local function turnCard(card, arrow, near_close)
    local button = assert(card[arrow])
    assert(button.enabled)
    UIManager:forceRePaint()
    local owner = card._kindle_dialog_owner
    local box = button.dimen
    local x = near_close and (box.x + box.w - 2) or (box.x + math.floor(box.w / 2))
    gesture("tap", Geom:new{ x = x, y = box.y + 2 })
    local next_card = top()
    assert(next_card ~= card and not UIManager:isWidgetShown(card) and next_card.scroll_text_w)
    assert(next_card._kindle_dialog_owner == owner)
    return next_card
end

local function findCard(card, note)
    while not card.item.note:find(note, 1, true) do
        assert(card.next_card and card.next_card.enabled, "Missing saved definition: " .. note)
        card = turnCard(card, "next_card")
    end
    return card
end

local function assertCaption(card, last_line, caption, word)
    local textbox = card.scroll_text_w.text_widget
    local source = assert(textbox.definition_source, "Definition source is missing")
    assert(textbox.text:sub(-#last_line - #"\n\u{00A0}") == last_line .. "\n\u{00A0}",
        "The source needs a row after the last line of the definition")
    assert(source.text:find(caption, 1, true) == 1)
    assert(source.face.size <= card.schedule_widget.face.size and source.fgcolor == card.schedule_widget.fgcolor,
        "The source should use the schedule style")
    if word then
        assert(source.text:find(word, #caption + 1, true), "Missing caption headword")
        local bold = assert(source._ptf_char_is_bold)
        assert(not bold[1] and bold[#source.charlist], "Only the source headword should be bold")
    end
end

return {
    openCard = openCard,
    openSaved = openSaved,
    turnCard = turnCard,
    findCard = findCard,
    assertCaption = assertCaption,
}
